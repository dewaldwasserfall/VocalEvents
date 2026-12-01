/**
 * Artist Portal authentication: passwords, sessions, invite/reset links and admin previews.
 *
 * This is the ONLY Artist Portal class allowed to write data, and it only ever writes:
 *   - Artist_Portal_Session__c records (login log + session store), and
 *   - the four Portal_* fields on Artist__c (password hash, failed attempts, lockout, password set time).
 * It never touches bookings, statements, payments or any other Artist__c field.
 *
 * Runs without sharing because the portal is used by the site guest user, who has no object access.
 * Every token is a 256-bit random value; only its SHA-256 hash is stored.
 */
public without sharing class ArtistPortalAuthService {
  public static final Integer SESSION_DAYS = 30;
  public static final Integer INVITE_HOURS = 72;
  public static final Integer RESET_HOURS = 1;
  public static final Integer PREVIEW_MINUTES = 30;
  public static final Integer MAX_FAILED_ATTEMPTS = 5;
  public static final Integer LOCK_MINUTES = 15;
  public static final Integer MIN_PASSWORD_LENGTH = 10;
  public static final Integer MAX_RESETS_PER_HOUR = 3;
  @TestVisible
  static final Integer HASH_ITERATIONS = 2000;
  static final Integer LAST_USED_REFRESH_MINUTES = 15;

  public static final String TYPE_SESSION = 'Session';
  public static final String TYPE_PREVIEW = 'Preview';
  public static final String TYPE_INVITE = 'Invite';
  public static final String TYPE_RESET = 'Password Reset';
  public static final String TYPE_ATTEMPT = 'Login Attempt';

  public static final String GENERIC_LOGIN_ERROR = 'Login failed. Check your username and password. After 5 failed attempts the account is locked for 15 minutes.';

  public class AuthException extends Exception {
  }

  /** Who the caller is, resolved from a session token. */
  public class ArtistContext {
    public Id artistId;
    public String artistName;
    public Boolean isPreview;
    public Id sessionId;
  }

  public class LoginResult {
    @AuraEnabled
    public String sessionToken;
    @AuraEnabled
    public String artistName;
    @AuraEnabled
    public Boolean isPreview;
    @AuraEnabled
    public Datetime expiresAt;
  }

  public class LinkInfo {
    @AuraEnabled
    public String artistName;
    @AuraEnabled
    public String linkType;
  }

  // ---------------------------------------------------------------- login / sessions

  public static LoginResult login(
    String username,
    String password,
    String userAgent
  ) {
    String cleanUsername = normaliseUsername(username);
    Artist__c artist = findArtistByUsername(cleanUsername);

    if (artist == null) {
      // Burn the same CPU as a real check so response time doesn't reveal which usernames exist.
      hashPassword(
        password == null ? '' : password,
        randomHex(16),
        HASH_ITERATIONS
      );
      logAttempt(null, cleanUsername, 'Unknown User', userAgent);
      throw new AuthException(GENERIC_LOGIN_ERROR);
    }
    if (
      artist.Portal_Locked_Until__c != null &&
      artist.Portal_Locked_Until__c > Datetime.now()
    ) {
      logAttempt(artist.Id, cleanUsername, 'Locked Out', userAgent);
      throw new AuthException(GENERIC_LOGIN_ERROR);
    }
    if (String.isBlank(artist.Portal_Password_Hash__c)) {
      logAttempt(artist.Id, cleanUsername, 'No Password Set', userAgent);
      throw new AuthException(GENERIC_LOGIN_ERROR);
    }
    if (!verifyPassword(password, artist.Portal_Password_Hash__c)) {
      registerFailure(artist);
      logAttempt(artist.Id, cleanUsername, 'Wrong Password', userAgent);
      throw new AuthException(GENERIC_LOGIN_ERROR);
    }

    if (
      artist.Portal_Failed_Attempts__c != null &&
      artist.Portal_Failed_Attempts__c > 0 ||
      artist.Portal_Locked_Until__c != null
    ) {
      update as system new Artist__c(
        Id = artist.Id,
        Portal_Failed_Attempts__c = 0,
        Portal_Locked_Until__c = null
      );
    }
    return startSession(
      artist,
      TYPE_SESSION,
      Datetime.now().addDays(SESSION_DAYS),
      userAgent,
      null
    );
  }

  /** Resolves a session token or throws. Used by every data endpoint. */
  public static ArtistContext resolveSession(String sessionToken) {
    Artist_Portal_Session__c s = findActiveToken(
      sessionToken,
      new Set<String>{ TYPE_SESSION, TYPE_PREVIEW }
    );
    if (
      s == null ||
      s.Artist__c == null ||
      String.isBlank(s.Artist__r.Google_Calendar_Id__c)
    ) {
      throw new AuthException('Your session has expired. Please log in again.');
    }
    if (
      s.Last_Used_At__c == null ||
      s.Last_Used_At__c < Datetime.now().addMinutes(-LAST_USED_REFRESH_MINUTES)
    ) {
      update as system new Artist_Portal_Session__c(
        Id = s.Id,
        Last_Used_At__c = Datetime.now()
      );
    }
    ArtistContext ctx = new ArtistContext();
    ctx.artistId = s.Artist__c;
    ctx.artistName = s.Artist__r.Name;
    ctx.isPreview = s.Type__c == TYPE_PREVIEW;
    ctx.sessionId = s.Id;
    return ctx;
  }

  public static void logout(String sessionToken) {
    Artist_Portal_Session__c s = findActiveToken(
      sessionToken,
      new Set<String>{ TYPE_SESSION, TYPE_PREVIEW }
    );
    if (s != null) {
      update as system new Artist_Portal_Session__c(
        Id = s.Id,
        Active__c = false,
        Outcome__c = 'Logged Out'
      );
    }
  }

  public static void changePassword(
    String sessionToken,
    String currentPassword,
    String newPassword
  ) {
    ArtistContext ctx = resolveSession(sessionToken);
    if (ctx.isPreview) {
      throw new AuthException('Passwords cannot be changed in preview mode.');
    }
    Artist__c artist = [
      SELECT Id, Portal_Password_Hash__c
      FROM Artist__c
      WHERE Id = :ctx.artistId
      WITH SYSTEM_MODE
    ];
    if (!verifyPassword(currentPassword, artist.Portal_Password_Hash__c)) {
      throw new AuthException('Your current password is incorrect.');
    }
    validateNewPassword(newPassword);
    setPassword(artist.Id, newPassword);
    revokeTokens(artist.Id, ctx.sessionId); // log out every other device
  }

  // ---------------------------------------------------------------- invite / reset links

  /**
   * Emails a reset link if the username belongs to an eligible artist. Always returns silently so the
   * response never reveals whether an account exists.
   */
  public static void requestPasswordReset(String username, String userAgent) {
    String cleanUsername = normaliseUsername(username);
    Artist__c artist = findArtistByUsername(cleanUsername);
    if (artist == null) {
      logAttempt(null, cleanUsername, 'Unknown User', userAgent, TYPE_RESET);
      return;
    }
    Integer recent = [
      SELECT COUNT()
      FROM Artist_Portal_Session__c
      WHERE
        Artist__c = :artist.Id
        AND Type__c = :TYPE_RESET
        AND Outcome__c = 'Sent'
        AND CreatedDate >= :Datetime.now().addHours(-1)
      WITH SYSTEM_MODE
    ];
    if (recent >= MAX_RESETS_PER_HOUR) {
      logAttempt(
        artist.Id,
        cleanUsername,
        'Rate Limited',
        userAgent,
        TYPE_RESET
      );
      return;
    }
    sendSetPasswordLink(artist, TYPE_RESET, userAgent, null);
  }

  /** Admin: email an invite (or reset, if a password exists) link. */
  public static void sendInvite(Id artistId) {
    Artist__c artist = loadArtist(artistId);
    if (String.isBlank(artist.Google_Calendar_Id__c)) {
      throw new AuthException(
        'Fill in the Google Calendar Id first. It is the artist\'s portal username and where the invite is sent.'
      );
    }
    String linkType = String.isBlank(artist.Portal_Password_Hash__c)
      ? TYPE_INVITE
      : TYPE_RESET;
    sendSetPasswordLink(
      artist,
      linkType,
      null,
      'Sent by ' + UserInfo.getName()
    );
  }

  /** Checks an invite/reset link before showing the set-password form. */
  public static LinkInfo checkSetPasswordLink(String linkToken) {
    Artist_Portal_Session__c link = findActiveToken(
      linkToken,
      new Set<String>{ TYPE_INVITE, TYPE_RESET }
    );
    if (
      link == null ||
      link.Artist__c == null ||
      String.isBlank(link.Artist__r.Google_Calendar_Id__c)
    ) {
      throw new AuthException(
        'This link has expired or has already been used. Request a new one with "Forgot password".'
      );
    }
    LinkInfo info = new LinkInfo();
    info.artistName = link.Artist__r.Name;
    info.linkType = link.Type__c;
    return info;
  }

  /** Sets the password from an invite/reset link, logs out every device, and logs this one in. */
  public static LoginResult completeSetPassword(
    String linkToken,
    String newPassword,
    String userAgent
  ) {
    Artist_Portal_Session__c link = findActiveToken(
      linkToken,
      new Set<String>{ TYPE_INVITE, TYPE_RESET }
    );
    if (
      link == null ||
      link.Artist__c == null ||
      String.isBlank(link.Artist__r.Google_Calendar_Id__c)
    ) {
      throw new AuthException(
        'This link has expired or has already been used. Request a new one with "Forgot password".'
      );
    }
    validateNewPassword(newPassword);
    update as system new Artist_Portal_Session__c(
      Id = link.Id,
      Active__c = false,
      Outcome__c = 'Used'
    );
    setPassword(link.Artist__c, newPassword);
    revokeTokens(link.Artist__c, null);
    update as system new Artist__c(
      Id = link.Artist__c,
      Portal_Failed_Attempts__c = 0,
      Portal_Locked_Until__c = null
    );
    return startSession(
      loadArtist(link.Artist__c),
      TYPE_SESSION,
      Datetime.now().addDays(SESSION_DAYS),
      userAgent,
      null
    );
  }

  // ---------------------------------------------------------------- admin tools

  /** Admin: a 30-minute read-only session for this artist, used by "Preview as artist". */
  public static LoginResult createPreview(Id artistId) {
    Artist__c artist = loadArtist(artistId);
    if (String.isBlank(artist.Google_Calendar_Id__c)) {
      throw new AuthException(
        'This artist has no Google Calendar Id, so they are not eligible for the portal.'
      );
    }
    return startSession(
      artist,
      TYPE_PREVIEW,
      Datetime.now().addMinutes(PREVIEW_MINUTES),
      null,
      'Preview by ' + UserInfo.getName()
    );
  }

  public static void unlock(Id artistId) {
    update as system new Artist__c(
      Id = artistId,
      Portal_Failed_Attempts__c = 0,
      Portal_Locked_Until__c = null
    );
  }

  /** Admin: end every session and link for this artist. */
  public static void revokeAll(Id artistId) {
    revokeTokens(artistId, null);
  }

  // ---------------------------------------------------------------- password hashing

  /** Format: v1$iterations$saltHex$hashHex. Iterated HMAC-SHA256 keyed with the password. */
  @TestVisible
  static String hashPassword(
    String password,
    String saltHex,
    Integer iterations
  ) {
    Blob key = Blob.valueOf(password);
    Blob h = Blob.valueOf(saltHex);
    for (Integer i = 0; i < iterations; i++) {
      h = Crypto.generateMac('hmacSHA256', h, key);
    }
    return 'v1$' +
      iterations +
      '$' +
      saltHex +
      '$' +
      EncodingUtil.convertToHex(h);
  }

  @TestVisible
  static Boolean verifyPassword(String password, String stored) {
    if (String.isBlank(password) || String.isBlank(stored)) {
      return false;
    }
    List<String> parts = stored.split('\\$');
    if (parts.size() != 4 || parts[0] != 'v1') {
      return false;
    }
    return constantTimeEquals(
      hashPassword(password, parts[2], Integer.valueOf(parts[1])),
      stored
    );
  }

  static Boolean constantTimeEquals(String a, String b) {
    if (a == null || b == null || a.length() != b.length()) {
      return false;
    }
    Integer diff = 0;
    for (Integer i = 0; i < a.length(); i++) {
      diff |= a.charAt(i) ^ b.charAt(i);
    }
    return diff == 0;
  }

  @TestVisible
  static void validateNewPassword(String newPassword) {
    if (newPassword == null || newPassword.length() < MIN_PASSWORD_LENGTH) {
      throw new AuthException(
        'Your password must be at least ' + MIN_PASSWORD_LENGTH + ' characters.'
      );
    }
    if (newPassword.length() > 200) {
      throw new AuthException('Your password is too long.');
    }
  }

  static void setPassword(Id artistId, String newPassword) {
    update as system new Artist__c(
      Id = artistId,
      Portal_Password_Hash__c = hashPassword(
        newPassword,
        randomHex(16),
        HASH_ITERATIONS
      ),
      Portal_Password_Set_At__c = Datetime.now()
    );
  }

  // ---------------------------------------------------------------- helpers

  public static String normaliseUsername(String username) {
    return username == null ? '' : username.trim().toLowerCase();
  }

  static Artist__c findArtistByUsername(String cleanUsername) {
    if (String.isBlank(cleanUsername)) {
      return null;
    }
    // Google_Calendar_Id__c is unique and case-insensitive; LIMIT 2 is a second guard against duplicates.
    List<Artist__c> matches = [
      SELECT
        Id,
        Name,
        Google_Calendar_Id__c,
        Portal_Password_Hash__c,
        Portal_Failed_Attempts__c,
        Portal_Locked_Until__c
      FROM Artist__c
      WHERE Google_Calendar_Id__c = :cleanUsername
      WITH SYSTEM_MODE
      LIMIT 2
    ];
    return matches.size() == 1 ? matches[0] : null;
  }

  static Artist__c loadArtist(Id artistId) {
    return [
      SELECT
        Id,
        Name,
        Google_Calendar_Id__c,
        Portal_Password_Hash__c,
        Portal_Failed_Attempts__c,
        Portal_Locked_Until__c
      FROM Artist__c
      WHERE Id = :artistId
      WITH SYSTEM_MODE
    ];
  }

  static void registerFailure(Artist__c artist) {
    Integer attempts =
      (artist.Portal_Failed_Attempts__c == null
        ? 0
        : artist.Portal_Failed_Attempts__c.intValue()) + 1;
    Artist__c upd = new Artist__c(
      Id = artist.Id,
      Portal_Failed_Attempts__c = attempts
    );
    if (attempts >= MAX_FAILED_ATTEMPTS) {
      upd.Portal_Failed_Attempts__c = 0;
      upd.Portal_Locked_Until__c = Datetime.now().addMinutes(LOCK_MINUTES);
    }
    update as system upd;
  }

  static LoginResult startSession(
    Artist__c artist,
    String type,
    Datetime expiresAt,
    String userAgent,
    String detail
  ) {
    String token = randomHex(32);
    insert as system new Artist_Portal_Session__c(
      Artist__c = artist.Id,
      Type__c = type,
      Outcome__c = 'Success',
      Token_Hash__c = sha256(token),
      Active__c = true,
      Expires_At__c = expiresAt,
      Last_Used_At__c = Datetime.now(),
      Username_Attempted__c = truncate(artist.Google_Calendar_Id__c),
      User_Agent__c = truncate(userAgent),
      Detail__c = truncate(detail)
    );
    LoginResult r = new LoginResult();
    r.sessionToken = token;
    r.artistName = artist.Name;
    r.isPreview = type == TYPE_PREVIEW;
    r.expiresAt = expiresAt;
    return r;
  }

  static void sendSetPasswordLink(
    Artist__c artist,
    String linkType,
    String userAgent,
    String detail
  ) {
    String token = randomHex(32);
    Datetime expiresAt = linkType == TYPE_INVITE
      ? Datetime.now().addHours(INVITE_HOURS)
      : Datetime.now().addHours(RESET_HOURS);
    insert as system new Artist_Portal_Session__c(
      Artist__c = artist.Id,
      Type__c = linkType,
      Outcome__c = 'Sent',
      Token_Hash__c = sha256(token),
      Active__c = true,
      Expires_At__c = expiresAt,
      Username_Attempted__c = truncate(artist.Google_Calendar_Id__c),
      User_Agent__c = truncate(userAgent),
      Detail__c = truncate(detail)
    );
    ArtistPortalEmail.sendSetPasswordEmail(
      artist,
      linkType,
      ArtistPortalEmail.portalUrl() + '?setpw=' + token,
      expiresAt
    );
  }

  static Artist_Portal_Session__c findActiveToken(
    String token,
    Set<String> types
  ) {
    if (String.isBlank(token) || token.length() != 64) {
      return null;
    }
    List<Artist_Portal_Session__c> rows = [
      SELECT
        Id,
        Type__c,
        Artist__c,
        Artist__r.Name,
        Artist__r.Google_Calendar_Id__c,
        Expires_At__c,
        Last_Used_At__c
      FROM Artist_Portal_Session__c
      WHERE
        Token_Hash__c = :sha256(token)
        AND Active__c = TRUE
        AND Type__c IN :types
        AND Expires_At__c > :Datetime.now()
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    return rows.isEmpty() ? null : rows[0];
  }

  static void revokeTokens(Id artistId, Id keepSessionId) {
    List<Artist_Portal_Session__c> active = [
      SELECT Id
      FROM Artist_Portal_Session__c
      WHERE Artist__c = :artistId AND Active__c = TRUE AND Id != :keepSessionId
      WITH SYSTEM_MODE
    ];
    for (Artist_Portal_Session__c s : active) {
      s.Active__c = false;
      s.Outcome__c = 'Revoked';
    }
    update as system active;
  }

  static void logAttempt(
    Id artistId,
    String username,
    String outcome,
    String userAgent
  ) {
    logAttempt(artistId, username, outcome, userAgent, TYPE_ATTEMPT);
  }

  static void logAttempt(
    Id artistId,
    String username,
    String outcome,
    String userAgent,
    String type
  ) {
    insert as system new Artist_Portal_Session__c(
      Artist__c = artistId,
      Type__c = type,
      Outcome__c = outcome,
      Active__c = false,
      Username_Attempted__c = truncate(username),
      User_Agent__c = truncate(userAgent)
    );
  }

  public static String randomHex(Integer bytes) {
    Blob key = Crypto.generateAesKey(256); // 32 random bytes from a CSPRNG
    String hex = EncodingUtil.convertToHex(key);
    while (hex.length() < bytes * 2) {
      hex += EncodingUtil.convertToHex(Crypto.generateAesKey(256));
    }
    return hex.substring(0, bytes * 2);
  }

  public static String sha256(String value) {
    return EncodingUtil.convertToHex(
      Crypto.generateDigest('SHA-256', Blob.valueOf(value))
    );
  }

  static String truncate(String s) {
    return s == null ? null : s.left(255);
  }
}

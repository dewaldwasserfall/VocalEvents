/**
 * Backs the artistPortalAdmin panel on the Artist record page (internal users only).
 * Invite / reset / unlock / log-out-everywhere need edit access to Artist__c.
 * Preview as artist shows the artist's financials, so it needs Modify All Data (admins).
 */
public with sharing class ArtistPortalAdminController {
  public class Status {
    @AuraEnabled
    public Boolean portalEnabled;
    @AuraEnabled
    public Boolean eligible;
    @AuraEnabled
    public String username;
    @AuraEnabled
    public Boolean passwordSet;
    @AuraEnabled
    public Datetime passwordSetAt;
    @AuraEnabled
    public Datetime lockedUntil;
    @AuraEnabled
    public Integer failedAttempts;
    @AuraEnabled
    public Datetime lastLogin;
    @AuraEnabled
    public Integer activeSessions;
    @AuraEnabled
    public Boolean canManage;
    @AuraEnabled
    public Boolean canPreview;
    @AuraEnabled
    public String portalUrl;
  }

  @AuraEnabled
  public static Status getStatus(Id artistId) {
    Artist__c a = [
      SELECT
        Google_Calendar_Id__c,
        Portal_Password_Hash__c,
        Portal_Password_Set_At__c,
        Portal_Locked_Until__c,
        Portal_Failed_Attempts__c
      FROM Artist__c
      WHERE Id = :artistId
      WITH SYSTEM_MODE
    ];
    Status s = new Status();
    s.portalEnabled = ArtistPortalController.isEnabled();
    s.eligible = String.isNotBlank(a.Google_Calendar_Id__c);
    s.username = a.Google_Calendar_Id__c;
    s.passwordSet = String.isNotBlank(a.Portal_Password_Hash__c);
    s.passwordSetAt = a.Portal_Password_Set_At__c;
    s.lockedUntil = a.Portal_Locked_Until__c != null &&
      a.Portal_Locked_Until__c > Datetime.now()
      ? a.Portal_Locked_Until__c
      : null;
    s.failedAttempts = a.Portal_Failed_Attempts__c == null
      ? 0
      : a.Portal_Failed_Attempts__c.intValue();
    List<Artist_Portal_Session__c> last = [
      SELECT CreatedDate
      FROM Artist_Portal_Session__c
      WHERE
        Artist__c = :artistId
        AND Type__c = :ArtistPortalAuthService.TYPE_SESSION
      WITH SYSTEM_MODE
      ORDER BY CreatedDate DESC
      LIMIT 1
    ];
    s.lastLogin = last.isEmpty() ? null : last[0].CreatedDate;
    s.activeSessions = [
      SELECT COUNT()
      FROM Artist_Portal_Session__c
      WHERE
        Artist__c = :artistId
        AND Active__c = TRUE
        AND Type__c = :ArtistPortalAuthService.TYPE_SESSION
        AND Expires_At__c > :Datetime.now()
      WITH SYSTEM_MODE
    ];
    s.canManage = canManage();
    s.canPreview = canPreview();
    s.portalUrl = ArtistPortalEmail.portalUrl();
    return s;
  }

  @AuraEnabled
  public static void sendInvite(Id artistId) {
    requireManage();
    run(new InviteAction(artistId));
  }

  @AuraEnabled
  public static void unlock(Id artistId) {
    requireManage();
    run(new UnlockAction(artistId));
  }

  @AuraEnabled
  public static void revokeAll(Id artistId) {
    requireManage();
    run(new RevokeAction(artistId));
  }

  /** Returns the preview URL (token in the query string, valid 30 minutes). */
  @AuraEnabled
  public static String createPreview(Id artistId) {
    if (!canPreview()) {
      throw aura('Only administrators can preview the portal as an artist.');
    }
    if (!ArtistPortalController.isEnabled()) {
      throw aura(
        'Turn on "Artist Portal Enabled" in Vocal Events Settings first.'
      );
    }
    try {
      ArtistPortalAuthService.LoginResult r = ArtistPortalAuthService.createPreview(
        artistId
      );
      return ArtistPortalEmail.portalUrl() + '?preview=' + r.sessionToken;
    } catch (Exception e) {
      throw aura(e.getMessage());
    }
  }

  // ------------------------------------------------------------------------------------------

  interface Action {
    void execute();
  }

  class InviteAction implements Action {
    Id artistId;
    InviteAction(Id artistId) {
      this.artistId = artistId;
    }
    public void execute() {
      if (!ArtistPortalController.isEnabled()) {
        throw new ArtistPortalAuthService.AuthException(
          'Turn on "Artist Portal Enabled" in Vocal Events Settings first, or the link in the email won\'t work.'
        );
      }
      ArtistPortalAuthService.sendInvite(artistId);
    }
  }
  class UnlockAction implements Action {
    Id artistId;
    UnlockAction(Id artistId) {
      this.artistId = artistId;
    }
    public void execute() {
      ArtistPortalAuthService.unlock(artistId);
    }
  }
  class RevokeAction implements Action {
    Id artistId;
    RevokeAction(Id artistId) {
      this.artistId = artistId;
    }
    public void execute() {
      ArtistPortalAuthService.revokeAll(artistId);
    }
  }

  static void run(Action a) {
    try {
      a.execute();
    } catch (Exception e) {
      throw aura(e.getMessage());
    }
  }

  static Boolean canManage() {
    return Schema.sObjectType.Artist__c.isUpdateable();
  }

  static Boolean canPreview() {
    return [
      SELECT PermissionsModifyAllData
      FROM Profile
      WHERE Id = :UserInfo.getProfileId()
      WITH SYSTEM_MODE
    ]
    .PermissionsModifyAllData;
  }

  static void requireManage() {
    if (!canManage()) {
      throw aura('You need edit access to Artists to manage portal access.');
    }
  }

  static AuraHandledException aura(String message) {
    AuraHandledException ex = new AuraHandledException(message);
    ex.setMessage(message);
    return ex;
  }
}

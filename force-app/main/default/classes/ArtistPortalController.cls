/**
 * Endpoints for the artistPortal LWC on the Portal Experience Cloud site (called as the site guest user).
 *
 * Every method:
 *   1. refuses to run unless VocalEventsSettings__c.Artist_Portal_Enabled__c is ticked (kill switch);
 *   2. for data, resolves the caller's session token to an artist first, so data is always scoped to
 *      the logged-in artist and nothing else.
 * Data comes from ArtistPortalDataService, which is read-only. Writes happen only in
 * ArtistPortalAuthService (login/session data) and ArtistPortalFileService (file index, download
 * requests, temporary download links). No business record is ever changed.
 */
public without sharing class ArtistPortalController {
  @AuraEnabled
  public static ArtistPortalAuthService.LoginResult login(
    String username,
    String password,
    String userAgent
  ) {
    guard();
    try {
      return ArtistPortalAuthService.login(username, password, userAgent);
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  @AuraEnabled
  public static void logout(String sessionToken) {
    guard();
    try {
      ArtistPortalAuthService.logout(sessionToken);
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  @AuraEnabled
  public static void requestPasswordReset(String username, String userAgent) {
    guard();
    try {
      ArtistPortalAuthService.requestPasswordReset(username, userAgent);
    } catch (Exception e) {
      // Never reveal anything about the account; log for admins and return silently.
      System.debug(
        LoggingLevel.ERROR,
        'Artist Portal reset failed: ' + e.getMessage()
      );
    }
  }

  @AuraEnabled
  public static ArtistPortalAuthService.LinkInfo checkSetPasswordLink(
    String linkToken
  ) {
    guard();
    try {
      return ArtistPortalAuthService.checkSetPasswordLink(linkToken);
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  @AuraEnabled
  public static ArtistPortalAuthService.LoginResult completeSetPassword(
    String linkToken,
    String newPassword,
    String userAgent
  ) {
    guard();
    try {
      return ArtistPortalAuthService.completeSetPassword(
        linkToken,
        newPassword,
        userAgent
      );
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  @AuraEnabled
  public static void changePassword(
    String sessionToken,
    String currentPassword,
    String newPassword
  ) {
    guard();
    try {
      ArtistPortalAuthService.changePassword(
        sessionToken,
        currentPassword,
        newPassword
      );
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  public class DashboardResponse {
    @AuraEnabled
    public Boolean isPreview;
    @AuraEnabled
    public ArtistPortalDataService.Dashboard data;
  }

  /**
   * @param refreshFiles true on the first load: also asks the internal side to refresh this artist's
   *        file index, so the portal picks up new callsheets/statements; the LWC reloads a few seconds later.
   */
  @AuraEnabled
  public static DashboardResponse getDashboard(
    String sessionToken,
    Boolean refreshFiles
  ) {
    guard();
    try {
      ArtistPortalAuthService.ArtistContext ctx = ArtistPortalAuthService.resolveSession(
        sessionToken
      );
      DashboardResponse r = new DashboardResponse();
      r.isPreview = ctx.isPreview;
      r.data = ArtistPortalDataService.getDashboard(ctx.artistId);
      if (refreshFiles == true) {
        ArtistPortalFileService.requestRefresh(ctx.artistId);
      }
      return r;
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  /** Starts preparing a download; poll getDownloadStatus with the returned Id. */
  @AuraEnabled
  public static Id requestDownload(
    String sessionToken,
    Id contentDocumentId,
    String userAgent
  ) {
    guard();
    try {
      ArtistPortalAuthService.ArtistContext ctx = ArtistPortalAuthService.resolveSession(
        sessionToken
      );
      return ArtistPortalFileService.requestDownload(
        ctx,
        contentDocumentId,
        userAgent
      );
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  @AuraEnabled
  public static ArtistPortalFileService.DownloadStatus getDownloadStatus(
    String sessionToken,
    Id requestId
  ) {
    guard();
    try {
      ArtistPortalAuthService.ArtistContext ctx = ArtistPortalAuthService.resolveSession(
        sessionToken
      );
      return ArtistPortalFileService.downloadStatus(ctx.artistId, requestId);
    } catch (Exception e) {
      throw toAura(e);
    }
  }

  // ------------------------------------------------------------------------------------------

  public static Boolean isEnabled() {
    VocalEventsSettings__c s = VocalEventsSettings__c.getOrgDefaults();
    return s != null && s.Artist_Portal_Enabled__c == true;
  }

  static void guard() {
    if (!isEnabled()) {
      throw aura(
        'The Artist Portal is not available right now. Please try again later.'
      );
    }
  }

  /** Known errors keep their friendly message; anything unexpected gets a generic one (no internals leak). */
  static AuraHandledException toAura(Exception e) {
    if (e instanceof AuraHandledException) {
      return (AuraHandledException) e;
    }
    if (e instanceof ArtistPortalAuthService.AuthException) {
      return aura(e.getMessage());
    }
    System.debug(
      LoggingLevel.ERROR,
      'Artist Portal error: ' +
        e.getTypeName() +
        ': ' +
        e.getMessage() +
        '\n' +
        e.getStackTraceString()
    );
    return aura(
      'Something went wrong. Please try again, or contact Vocal Events if it keeps happening.'
    );
  }

  static AuraHandledException aura(String message) {
    AuraHandledException ex = new AuraHandledException(message);
    ex.setMessage(message);
    return ex;
  }
}

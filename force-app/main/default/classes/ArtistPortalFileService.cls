/**
 * Artist Portal file handling.
 *
 * Salesforce never lets a site guest user see Files (ContentDocument / ContentVersion / links / share
 * links), not even from system-mode Apex. So the portal never touches files as the guest:
 *
 *   guest side (ArtistPortalController)       internal side (ArtistPortalRequestTrigger, runs as admin@)
 *   ------------------------------------       -----------------------------------------------------------
 *   requestRefresh(artistId)  ── event ──▶    refreshFiles: rebuild Artist_Portal_File__c index of the
 *                                             artist's callsheet + statement PDFs
 *   requestDownload(ctx, doc) ── event ──▶    prepareDownloads: re-check the file is the artist's, create
 *   downloadStatus(...)       ◀── polls ──    a share link that expires after 5 minutes, store its URL
 *                                             deleteExpiredLinks: remove those links once expired
 *
 * Writes here are limited to: Artist_Portal_File__c (the index), Artist_Portal_Session__c download
 * rows, and the temporary ContentDistribution links. Bookings, statements, payments and the files
 * themselves are never modified.
 */
public without sharing class ArtistPortalFileService {
  public static final String KIND_REFRESH = 'RefreshFiles';
  public static final String KIND_DOWNLOAD = 'Download';
  public static final String KIND_CALLSHEET = 'Callsheet';
  public static final String KIND_STATEMENT = 'Statement';
  public static final Integer LINK_MINUTES = 5;
  static final String LINK_NAME_PREFIX = 'Artist Portal download ';
  static final Integer MAX_RECORDS = 2000;

  public class DownloadStatus {
    @AuraEnabled
    public String status; // Pending | Success | Failed
    @AuraEnabled
    public String url;
    @AuraEnabled
    public String message;
  }

  // ================================================================ guest side

  public static void requestRefresh(Id artistId) {
    publish(
      new Artist_Portal_Request__e(
        Kind__c = KIND_REFRESH,
        Artist_Id__c = artistId
      )
    );
  }

  /** Logs the download request and asks the internal side to prepare a link. Returns the request Id to poll. */
  public static Id requestDownload(
    ArtistPortalAuthService.ArtistContext ctx,
    Id contentDocumentId,
    String userAgent
  ) {
    Boolean known =
      contentDocumentId != null &&
      [
        SELECT COUNT()
        FROM Artist_Portal_File__c
        WHERE
          Artist__c = :ctx.artistId
          AND Content_Document_Id__c = :contentDocumentId
        WITH SYSTEM_MODE
      ] > 0;
    if (!known) {
      throw new ArtistPortalAuthService.AuthException(
        'That file is not available.'
      );
    }
    Artist_Portal_Session__c req = new Artist_Portal_Session__c(
      Artist__c = ctx.artistId,
      Type__c = 'File Download',
      Outcome__c = 'Pending',
      Active__c = false,
      Content_Document_Id__c = contentDocumentId,
      User_Agent__c = userAgent == null ? null : userAgent.left(255),
      Detail__c = ctx.isPreview ? 'Admin preview' : null
    );
    insert as system req;
    publish(
      new Artist_Portal_Request__e(
        Kind__c = KIND_DOWNLOAD,
        Artist_Id__c = ctx.artistId,
        Request_Id__c = req.Id
      )
    );
    return req.Id;
  }

  public static DownloadStatus downloadStatus(Id artistId, Id requestId) {
    List<Artist_Portal_Session__c> rows = [
      SELECT Outcome__c, Download_Url__c, Detail__c, Expires_At__c
      FROM Artist_Portal_Session__c
      WHERE
        Id = :requestId
        AND Artist__c = :artistId
        AND Type__c = 'File Download'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    DownloadStatus s = new DownloadStatus();
    if (rows.isEmpty()) {
      s.status = 'Failed';
      s.message = 'That download was not found.';
      return s;
    }
    Artist_Portal_Session__c r = rows[0];
    if (
      r.Outcome__c == 'Success' &&
      r.Expires_At__c != null &&
      r.Expires_At__c > Datetime.now()
    ) {
      s.status = 'Success';
      s.url = r.Download_Url__c;
    } else if (r.Outcome__c == 'Pending') {
      s.status = 'Pending';
    } else {
      s.status = 'Failed';
      if (r.Outcome__c != 'Failed') {
        s.message = 'The download link has expired. Please try again.';
      } else if (
        String.isBlank(r.Detail__c) || r.Detail__c.startsWith('Error:')
      ) {
        s.message = 'The file could not be prepared. Please try again, or ask Vocal Events to send it to you.';
      } else {
        s.message = r.Detail__c;
      }
    }
    return s;
  }

  /** EventBus.publish reports failures in its result rather than throwing; surface them. */
  static void publish(Artist_Portal_Request__e e) {
    Database.SaveResult r = EventBus.publish(e);
    if (!r.isSuccess()) {
      String why = r.getErrors().isEmpty()
        ? 'unknown'
        : r.getErrors()[0].getMessage();
      System.debug(
        LoggingLevel.ERROR,
        'Artist Portal request could not be published: ' + why
      );
      throw new ArtistPortalAuthService.AuthException(
        'Files are unavailable right now. Please try again later, or ask Vocal Events to send it to you.'
      );
    }
  }

  // ================================================================ internal side (event subscriber)

  public static void handle(List<Artist_Portal_Request__e> events) {
    Set<Id> refreshArtists = new Set<Id>();
    Set<Id> downloadRequests = new Set<Id>();
    for (Artist_Portal_Request__e e : events) {
      try {
        if (e.Kind__c == KIND_REFRESH && String.isNotBlank(e.Artist_Id__c)) {
          refreshArtists.add(Id.valueOf(e.Artist_Id__c));
        } else if (
          e.Kind__c == KIND_DOWNLOAD && String.isNotBlank(e.Request_Id__c)
        ) {
          downloadRequests.add(Id.valueOf(e.Request_Id__c));
        }
      } catch (Exception ex) {
        System.debug(
          LoggingLevel.ERROR,
          'Artist Portal: bad request event ' + e + ': ' + ex.getMessage()
        );
      }
    }
    if (!refreshArtists.isEmpty()) {
      Savepoint sp = Database.setSavepoint();
      try {
        refreshFiles(refreshArtists);
      } catch (Exception ex) {
        Database.rollback(sp);
        System.debug(
          LoggingLevel.ERROR,
          'Artist Portal file refresh failed: ' +
            ex.getMessage() +
            '\n' +
            ex.getStackTraceString()
        );
      }
    }
    if (!downloadRequests.isEmpty()) {
      Savepoint sp = Database.setSavepoint();
      try {
        prepareDownloads(downloadRequests);
      } catch (Exception ex) {
        Database.rollback(sp);
        markFailed(downloadRequests, ex);
      }
    }
    try {
      deleteExpiredLinks();
    } catch (Exception ex) {
      System.debug(
        LoggingLevel.ERROR,
        'Artist Portal link cleanup failed: ' + ex.getMessage()
      );
    }
  }

  /** Never leave the artist's screen waiting: an unexpected error still ends the request. */
  static void markFailed(Set<Id> requestIds, Exception ex) {
    List<Artist_Portal_Session__c> rows = [
      SELECT Id
      FROM Artist_Portal_Session__c
      WHERE Id IN :requestIds AND Outcome__c = 'Pending'
      WITH SYSTEM_MODE
    ];
    for (Artist_Portal_Session__c r : rows) {
      r.Outcome__c = 'Failed';
      r.Detail__c = ('Error: ' +
        ex.getTypeName() +
        ': ' +
        ex.getMessage())
        .left(255);
    }
    update as system rows;
  }

  /** Rebuilds the file index for these artists from the real Files data. */
  public static void refreshFiles(Set<Id> artistIds) {
    List<Artist_Portal_File__c> desired = discover(artistIds);
    Set<String> keep = new Set<String>();
    for (Artist_Portal_File__c f : desired) {
      keep.add(f.Key__c);
    }
    if (!desired.isEmpty()) {
      upsert as system desired Key__c;
    }
    List<Artist_Portal_File__c> stale = [
      SELECT Id
      FROM Artist_Portal_File__c
      WHERE Artist__c IN :artistIds AND Key__c NOT IN :keep
      WITH SYSTEM_MODE
    ];
    if (!stale.isEmpty()) {
      delete as system stale;
    }
  }

  public static void prepareDownloads(Set<Id> requestIds) {
    List<Artist_Portal_Session__c> requests = [
      SELECT Id, Artist__c, Content_Document_Id__c
      FROM Artist_Portal_Session__c
      WHERE
        Id IN :requestIds
        AND Type__c = 'File Download'
        AND Outcome__c = 'Pending'
      WITH SYSTEM_MODE
    ];
    if (requests.isEmpty()) {
      return;
    }
    Set<Id> artistIds = new Set<Id>();
    for (Artist_Portal_Session__c r : requests) {
      artistIds.add(r.Artist__c);
    }
    // Re-check against the real Files data, not just the index.
    Map<Id, Set<String>> allowedByArtist = new Map<Id, Set<String>>();
    for (Artist_Portal_File__c f : discover(artistIds)) {
      if (!allowedByArtist.containsKey(f.Artist__c)) {
        allowedByArtist.put(f.Artist__c, new Set<String>());
      }
      allowedByArtist.get(f.Artist__c).add(f.Content_Document_Id__c);
    }

    for (Artist_Portal_Session__c r : requests) {
      try {
        Set<String> allowed = allowedByArtist.get(r.Artist__c);
        if (allowed == null || !allowed.contains(r.Content_Document_Id__c)) {
          fail(r, 'That file is not available.');
          continue;
        }
        ContentVersion v = [
          SELECT Id, Title
          FROM ContentVersion
          WHERE
            ContentDocumentId = :r.Content_Document_Id__c
            AND IsLatest = TRUE
          WITH SYSTEM_MODE
          LIMIT 1
        ];
        Datetime expires = Datetime.now().addMinutes(LINK_MINUTES);
        ContentDistribution link = new ContentDistribution(
          Name = (LINK_NAME_PREFIX + r.Id).left(100),
          ContentVersionId = v.Id,
          PreferencesAllowOriginalDownload = true,
          PreferencesAllowPDFDownload = true,
          PreferencesAllowViewInBrowser = true,
          PreferencesLinkLatestVersion = false,
          PreferencesNotifyOnVisit = false,
          PreferencesNotifyRndtnComplete = false,
          PreferencesPasswordRequired = false,
          PreferencesExpires = true,
          ExpiryDate = expires
        );
        insert as system link;
        link = [
          SELECT ContentDownloadUrl, DistributionPublicUrl
          FROM ContentDistribution
          WHERE Id = :link.Id
          WITH SYSTEM_MODE
        ];
        r.Download_Url__c = String.isNotBlank(link.ContentDownloadUrl)
          ? link.ContentDownloadUrl
          : link.DistributionPublicUrl;
        r.Content_Distribution_Id__c = link.Id;
        r.Expires_At__c = expires;
        r.Outcome__c = 'Success';
        r.Detail__c = v.Title == null ? null : v.Title.left(255);
      } catch (Exception ex) {
        System.debug(
          LoggingLevel.ERROR,
          'Artist Portal download failed for ' + r.Id + ': ' + ex.getMessage()
        );
        fail(r, 'Error: ' + ex.getTypeName() + ': ' + ex.getMessage());
      }
    }
    update as system requests;
  }

  /** Deletes temporary download links once they have expired. */
  public static void deleteExpiredLinks() {
    List<Artist_Portal_Session__c> expired = [
      SELECT Id, Content_Distribution_Id__c
      FROM Artist_Portal_Session__c
      WHERE
        Type__c = 'File Download'
        AND Content_Distribution_Id__c != NULL
        AND Expires_At__c < :Datetime.now()
      WITH SYSTEM_MODE
      LIMIT 200
    ];
    if (expired.isEmpty()) {
      return;
    }
    Set<Id> linkIds = new Set<Id>();
    for (Artist_Portal_Session__c r : expired) {
      linkIds.add(r.Content_Distribution_Id__c);
      r.Content_Distribution_Id__c = null;
      r.Download_Url__c = null;
    }
    List<ContentDistribution> links = [
      SELECT Id
      FROM ContentDistribution
      WHERE Id IN :linkIds AND Name LIKE :(LINK_NAME_PREFIX + '%')
      WITH SYSTEM_MODE
    ];
    if (!links.isEmpty()) {
      delete as system links;
    }
    update as system expired;
  }

  // ================================================================ helpers

  /**
   * Every callsheet PDF on the artists' bookings (title starts with "callsheet", any case; Word copies
   * and images ignored) and every statement PDF (title starts with "artist statement").
   */
  @TestVisible
  static List<Artist_Portal_File__c> discover(Set<Id> artistIds) {
    Map<Id, Id> artistByRecord = new Map<Id, Id>();
    Map<Id, String> kindByRecord = new Map<Id, String>();
    for (Booking_Form__c b : [
      SELECT Id, Artist__c
      FROM Booking_Form__c
      WHERE Artist__c IN :artistIds
      WITH SYSTEM_MODE
      LIMIT :MAX_RECORDS
    ]) {
      artistByRecord.put(b.Id, b.Artist__c);
      kindByRecord.put(b.Id, KIND_CALLSHEET);
    }
    for (Artist_Statement__c s : [
      SELECT Id, Artist__c
      FROM Artist_Statement__c
      WHERE Artist__c IN :artistIds
      WITH SYSTEM_MODE
      LIMIT :MAX_RECORDS
    ]) {
      artistByRecord.put(s.Id, s.Artist__c);
      kindByRecord.put(s.Id, KIND_STATEMENT);
    }
    List<Artist_Portal_File__c> result = new List<Artist_Portal_File__c>();
    if (artistByRecord.isEmpty()) {
      return result;
    }
    Set<Id> recordIds = artistByRecord.keySet();
    for (ContentDocumentLink l : [
      SELECT
        LinkedEntityId,
        ContentDocumentId,
        ContentDocument.Title,
        ContentDocument.FileExtension,
        ContentDocument.CreatedDate
      FROM ContentDocumentLink
      WHERE LinkedEntityId IN :recordIds
      WITH SYSTEM_MODE
    ]) {
      String kind = kindByRecord.get(l.LinkedEntityId);
      if (
        !isPortalFile(
          kind,
          l.ContentDocument.Title,
          l.ContentDocument.FileExtension
        )
      ) {
        continue;
      }
      Boolean isCallsheet = kind == KIND_CALLSHEET;
      result.add(
        new Artist_Portal_File__c(
          Name = l.ContentDocument.Title.left(80),
          Key__c = String.valueOf(l.LinkedEntityId) +
            ':' +
            String.valueOf(l.ContentDocumentId),
          Artist__c = artistByRecord.get(l.LinkedEntityId),
          Booking_Form__c = isCallsheet ? l.LinkedEntityId : null,
          Artist_Statement__c = isCallsheet ? null : l.LinkedEntityId,
          Content_Document_Id__c = l.ContentDocumentId,
          Kind__c = kind,
          File_Created__c = l.ContentDocument.CreatedDate
        )
      );
    }
    return result;
  }

  @TestVisible
  static Boolean isPortalFile(String kind, String title, String extension) {
    String t = title == null ? '' : title.trim().toLowerCase();
    String ext = extension == null ? '' : extension.toLowerCase();
    if (ext != 'pdf') {
      return false;
    }
    if (kind == KIND_CALLSHEET) {
      return t.startsWith('callsheet');
    }
    if (kind == KIND_STATEMENT) {
      return t.startsWith('artist statement');
    }
    return false;
  }

  static void fail(Artist_Portal_Session__c r, String message) {
    r.Outcome__c = 'Failed';
    r.Detail__c = message.left(255);
  }
}

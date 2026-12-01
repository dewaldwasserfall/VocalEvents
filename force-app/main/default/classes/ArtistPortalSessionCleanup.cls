/**
 * Deletes Artist Portal login/session records older than 12 months, and any expired temporary
 * download links (normally removed as soon as the next portal request comes in).
 * Schedule weekly:  System.schedule('Artist Portal session cleanup', '0 0 3 ? * SUN', new ArtistPortalSessionCleanup());
 */
public without sharing class ArtistPortalSessionCleanup implements Schedulable {
  public static final Integer KEEP_MONTHS = 12;

  public void execute(SchedulableContext ctx) {
    run();
  }

  public static Integer run() {
    ArtistPortalFileService.deleteExpiredLinks();
    Datetime cutoff = Datetime.now().addMonths(-KEEP_MONTHS);
    List<Artist_Portal_Session__c> old = [
      SELECT Id
      FROM Artist_Portal_Session__c
      WHERE CreatedDate < :cutoff
      WITH SYSTEM_MODE
      LIMIT 9000
    ];
    delete as system old;
    return old.size();
  }
}

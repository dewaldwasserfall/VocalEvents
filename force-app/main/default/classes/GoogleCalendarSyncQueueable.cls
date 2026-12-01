/**
 * Real-time path: Booking_Form__c records synced to Google Calendar in their own async
 * transaction. Enqueued by GoogleCalendarSyncRequestTrigger, so it runs as that subscriber's
 * configured user, and the callout never shares a transaction with the record save that
 * triggered it.
 */
public with sharing class GoogleCalendarSyncQueueable implements Queueable, Database.AllowsCallouts {
  private final List<Id> bookingFormIds;

  public GoogleCalendarSyncQueueable(Id bookingFormId) {
    this(new List<Id>{ bookingFormId });
  }

  public GoogleCalendarSyncQueueable(List<Id> bookingFormIds) {
    this.bookingFormIds = bookingFormIds;
  }

  public void execute(QueueableContext context) {
    GoogleCalendarSyncService.syncAll(bookingFormIds);
  }
}

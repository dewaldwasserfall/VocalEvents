/**
 * Subscriber for Google_Calendar_Sync_Request__e. Runs as the user configured in
 * GoogleCalendarSyncRequestTriggerConfig (the Vocal Events admin), not as whoever saved the
 * Booking Form - so the Google callout has External Credential Principal Access even when the
 * booking came in through the Portal guest user. Batch size is capped at 25 in that config so one
 * queueable never exceeds the 100-callout limit (each booking makes at most 2 callouts).
 */
trigger GoogleCalendarSyncRequestTrigger on Google_Calendar_Sync_Request__e(
  after insert
) {
  Set<Id> bookingFormIds = new Set<Id>();
  for (Google_Calendar_Sync_Request__e request : Trigger.new) {
    if (String.isNotBlank(request.Booking_Form_Id__c)) {
      bookingFormIds.add(Id.valueOf(request.Booking_Form_Id__c));
    }
  }
  if (!bookingFormIds.isEmpty()) {
    System.enqueueJob(
      new GoogleCalendarSyncQueueable(new List<Id>(bookingFormIds))
    );
  }
}

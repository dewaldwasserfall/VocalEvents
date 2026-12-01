/**
 * Invocable action called from Booking_Form_RT_Sync_Google_Calendar (RecordAfterSave) whenever a
 * Booking Form is created, or its Stage, Town, Date of Performance, End Date, or Artist changes.
 *
 * Publishes one Google_Calendar_Sync_Request__e per id rather than enqueueing the sync directly.
 * The callout needs External Credential Principal Access, and around half of all bookings are
 * created by the Portal guest user, who must never get that. The event's subscriber
 * (GoogleCalendarSyncRequestTrigger) runs as the admin user set in
 * GoogleCalendarSyncRequestTriggerConfig, so the sync always runs as a user who has access.
 * Events publish after commit, so the subscriber never sees an unsaved booking.
 */
public with sharing class GoogleCalendarSyncAction {
  @InvocableMethod(
    label='Sync Booking Form to Google Calendar'
    description='Requests a Google Calendar sync for each Booking Form id.'
  )
  public static void syncBookings(List<Id> bookingFormIds) {
    if (GoogleCalendarSyncControl.bypassAutomaticSync) {
      return;
    }
    List<Google_Calendar_Sync_Request__e> requests = new List<Google_Calendar_Sync_Request__e>();
    for (Id bookingFormId : bookingFormIds) {
      requests.add(
        new Google_Calendar_Sync_Request__e(Booking_Form_Id__c = bookingFormId)
      );
    }
    EventBus.publish(requests);
  }
}

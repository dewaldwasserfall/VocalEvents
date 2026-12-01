/**
 * Subscriber for Artist_Portal_Request__e. Runs as the user set in ArtistPortalRequestTriggerConfig
 * (the Vocal Events admin), because the Portal guest user who publishes these events cannot see
 * Salesforce Files. See ArtistPortalFileService.
 */
trigger ArtistPortalRequestTrigger on Artist_Portal_Request__e(after insert) {
  ArtistPortalFileService.handle(Trigger.new);
}

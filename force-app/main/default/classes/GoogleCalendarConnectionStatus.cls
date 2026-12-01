/**
 * Answers "has someone clicked Authenticate for this artist's Google Calendar yet?", so the sync
 * can quietly skip artists who aren't connected instead of recording a failure (and emailing an
 * alert) on every one of their Booking Form saves.
 *
 * Relies on the naming convention every artist's credential pair follows:
 *   GoogleCal_<ArtistKey>_NamedCred  ->  GoogleCal_<ArtistKey>_ExtCred
 *
 * If the status can't be read for any reason, the artist is treated as connected - the sync then
 * attempts the callout and any real problem surfaces on the record as it did before this check.
 */
public with sharing class GoogleCalendarConnectionStatus {
  // Per-transaction cache, keyed by Named Credential API name. Tests pre-populate it to stand in
  // for ConnectApi, which can't report a real authentication status inside a test.
  @TestVisible
  private static Map<String, Boolean> authenticatedByNamedCredential = new Map<String, Boolean>();

  public static Boolean isAuthenticated(String namedCredentialName) {
    if (!authenticatedByNamedCredential.containsKey(namedCredentialName)) {
      authenticatedByNamedCredential.put(
        namedCredentialName,
        lookUpAuthenticated(namedCredentialName)
      );
    }
    return authenticatedByNamedCredential.get(namedCredentialName);
  }

  @TestVisible
  private static Boolean lookUpAuthenticated(String namedCredentialName) {
    String externalCredentialName =
      namedCredentialName.removeEnd('_NamedCred') + '_ExtCred';
    try {
      return allPrincipalsAuthenticated(
        ConnectApi.NamedCredentials.getExternalCredential(
            externalCredentialName
          )
          .principals
      );
    } catch (Exception e) {
      return true;
    }
  }

  @TestVisible
  private static Boolean allPrincipalsAuthenticated(
    List<ConnectApi.ExternalCredentialPrincipal> principals
  ) {
    if (principals == null || principals.isEmpty()) {
      return false;
    }
    for (ConnectApi.ExternalCredentialPrincipal principal : principals) {
      if (
        principal.authenticationStatus !=
        ConnectApi.CredentialAuthenticationStatus.Configured
      ) {
        return false;
      }
    }
    return true;
  }
}

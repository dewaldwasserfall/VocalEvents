/**
 * Builds and sends Artist Portal invite / password-reset emails from admin@vocalevents.co.za,
 * and works out the portal page URL used in links.
 */
public without sharing class ArtistPortalEmail {
  public static final String SENDER_ADDRESS = 'admin@vocalevents.co.za';
  static final String PORTAL_NETWORK_NAME = 'Portal';
  static final String PORTAL_PAGE_PATH = 'artist-page';

  @TestVisible
  static List<Messaging.SingleEmailMessage> sentForTest = new List<Messaging.SingleEmailMessage>();

  /** Full URL of the Artist Portal page, from settings or worked out from the Portal site. */
  public static String portalUrl() {
    VocalEventsSettings__c settings = VocalEventsSettings__c.getOrgDefaults();
    if (settings != null && String.isNotBlank(settings.Artist_Portal_URL__c)) {
      return settings.Artist_Portal_URL__c.removeEnd('/');
    }
    List<Network> nets = [
      SELECT Id
      FROM Network
      WHERE Name = :PORTAL_NETWORK_NAME
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    String loginUrl = nets.isEmpty() || Test.isRunningTest()
      ? null
      : Network.getLoginUrl(nets[0].Id);
    if (String.isBlank(loginUrl)) {
      return 'https://example.invalid/portal/s/' + PORTAL_PAGE_PATH;
    }
    return loginUrl.substringBeforeLast('/') + '/' + PORTAL_PAGE_PATH;
  }

  public static void sendSetPasswordEmail(
    Artist__c artist,
    String linkType,
    String link,
    Datetime expiresAt
  ) {
    Boolean invite = linkType == ArtistPortalAuthService.TYPE_INVITE;
    String validFor = invite
      ? ArtistPortalAuthService.INVITE_HOURS + ' hours'
      : ArtistPortalAuthService.RESET_HOURS + ' hour';
    String subject = invite
      ? 'Your Vocal Events Artist Portal invite'
      : 'Reset your Vocal Events Artist Portal password';
    String intro = invite
      ? 'You now have access to the Vocal Events Artist Portal, where you can see your bookings, callsheets, statements and payments.'
      : 'We received a request to reset your Vocal Events Artist Portal password. If this wasn\'t you, you can ignore this email.';
    String button = invite ? 'Set your password' : 'Reset your password';

    String html =
      '<div style="font-family:Helvetica,Arial,sans-serif;max-width:520px;margin:0 auto;color:#2b2b2b">' +
      '<div style="background:#a05b54;color:#fff;padding:18px 24px;border-radius:8px 8px 0 0;font-size:18px;font-weight:bold">Vocal Events Artist Portal</div>' +
      '<div style="border:1px solid #eadad8;border-top:none;padding:24px;border-radius:0 0 8px 8px">' +
      '<p>Hi ' +
      artist.Name.escapeHtml4() +
      ',</p>' +
      '<p>' +
      intro +
      '</p>' +
      '<p>Your username is <strong>' +
      artist.Google_Calendar_Id__c.escapeHtml4() +
      '</strong>.</p>' +
      '<p style="text-align:center;margin:28px 0"><a href="' +
      link +
      '" style="background:#a05b54;color:#fff;text-decoration:none;padding:12px 24px;border-radius:6px;font-weight:bold">' +
      button +
      '</a></p>' +
      '<p style="font-size:13px;color:#666">This link works once and expires in ' +
      validFor +
      '. If the button doesn\'t work, copy this address into your browser:<br>' +
      link +
      '</p>' +
      '<p>Vocal Events</p></div></div>';
    String text =
      'Hi ' +
      artist.Name +
      ',\n\n' +
      intro +
      '\n\nYour username is ' +
      artist.Google_Calendar_Id__c +
      '.\n\n' +
      button +
      ': ' +
      link +
      '\n\nThis link works once and expires in ' +
      validFor +
      '.\n\nVocal Events';

    Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
    List<OrgWideEmailAddress> owa = [
      SELECT Id
      FROM OrgWideEmailAddress
      WHERE Address = :SENDER_ADDRESS
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    if (!owa.isEmpty()) {
      mail.setOrgWideEmailAddressId(owa[0].Id);
    }
    mail.setToAddresses(new List<String>{ artist.Google_Calendar_Id__c });
    mail.setSubject(subject);
    mail.setHtmlBody(html);
    mail.setPlainTextBody(text);
    mail.setSaveAsActivity(false);
    mail.setUseSignature(false);

    if (Test.isRunningTest()) {
      sentForTest.add(mail);
    } else {
      Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
    }
  }
}

/**
 * Covers the Artist Portal: password hashing, login/lockout, invite/reset links, sessions, preview,
 * kill switch, dashboard data, file access rules, admin panel, cleanup, and the read-only guarantee.
 *
 * Booking_Form__c carries unrelated record-triggered automation in this org; data setup mirrors
 * GoogleCalendarSyncServiceTest (minimum valid fields, Google Calendar sync bypassed).
 */
@IsTest
private class ArtistPortalTest {
  static final String USERNAME = 'portal.artist@example.com';
  static final String PASSWORD = 'correct horse battery';

  @TestSetup
  static void setup() {
    GoogleCalendarSyncControl.bypassAutomaticSync = true;
    insert as system new VocalEventsSettings__c(
      SetupOwnerId = UserInfo.getOrganizationId(),
      Artist_Portal_Enabled__c = true,
      Artist_Portal_URL__c = 'https://example.my.site.com/portal/s/artist-page',
      VAT__c = 15
    );
    Town__c town = new Town__c(
      Name = 'Klerksdorp',
      Province__c = 'North West',
      Geolocation__Latitude__s = -26.8659,
      Geolocation__Longitude__s = 26.6666
    );
    insert as system town;
    Account acc = new Account(
      Name = 'Portal Invoice Account',
      Can_send_Quotes_and_Invoices__c = true
    );
    insert as system acc;
    Artist__c artist = new Artist__c(
      Name = 'Portal Artist',
      Email__c = 'admin@example.com',
      Is_Active__c = true,
      Home_Town__c = town.Id,
      Invoice_Account__c = acc.Id,
      Invoice_Type__c = 'Invoice',
      Google_Calendar_Id__c = USERNAME,
      Commission__c = 20,
      Record_Company_Commission__c = 10
    );
    Artist__c other = new Artist__c(
      Name = 'Other Artist',
      Email__c = 'admin@example.com',
      Is_Active__c = true,
      Home_Town__c = town.Id,
      Invoice_Account__c = acc.Id,
      Invoice_Type__c = 'Invoice',
      Google_Calendar_Id__c = 'other.artist@example.com'
    );
    insert as system new List<Artist__c>{ artist, other };
    Contact agent = new Contact(
      LastName = 'Agent',
      Email = 'agent.portal@example.com',
      Agent__c = true
    );
    insert as system agent;

    Booking_Form__c upcoming = new Booking_Form__c(
      Artist__c = artist.Id,
      Agent__c = agent.Id,
      Town_or_City__c = town.Id,
      Date_of_Performance__c = Date.today().addDays(10),
      Stage__c = 'Confirmed'
    );
    Booking_Form__c past = new Booking_Form__c(
      Artist__c = artist.Id,
      Agent__c = agent.Id,
      Town_or_City__c = town.Id,
      Date_of_Performance__c = Date.today().addDays(-10),
      Stage__c = 'Completed'
    );
    Booking_Form__c otherBooking = new Booking_Form__c(
      Artist__c = other.Id,
      Agent__c = agent.Id,
      Town_or_City__c = town.Id,
      Date_of_Performance__c = Date.today().addDays(5),
      Stage__c = 'Confirmed'
    );
    insert as system new List<Booking_Form__c>{ upcoming, past, otherBooking };

    insert as system new List<ContentVersion>{
      file('Callsheet - Portal Artist Klerksdorp', 'pdf', upcoming.Id),
      file('Callsheet - Portal Artist Klerksdorp', 'docx', past.Id), // Word copy: ignored
      file('CONTRACT - Portal Artist Klerksdorp', 'pdf', past.Id), // not a callsheet: ignored
      file('Callsheet - Other Artist', 'pdf', otherBooking.Id) // someone else's
    };
    insert as system new Payment_to_Artist__c(
      Name = 'Portal Artist Nov',
      Artist__c = artist.Id,
      Amount__c = 1000,
      Date_of_Payment__c = Date.today()
    );
  }

  static ContentVersion file(String title, String ext, Id linkedTo) {
    return new ContentVersion(
      Title = title,
      PathOnClient = title + '.' + ext,
      VersionData = Blob.valueOf('%PDF-test ' + title),
      FirstPublishLocationId = linkedTo
    );
  }

  static Artist__c artist() {
    return [
      SELECT
        Id,
        Name,
        Portal_Password_Hash__c,
        Portal_Failed_Attempts__c,
        Portal_Locked_Until__c
      FROM Artist__c
      WHERE Google_Calendar_Id__c = :USERNAME
      WITH SYSTEM_MODE
    ];
  }

  /** Sets a password the way a real artist would: invite email -> link -> set password. */
  static ArtistPortalAuthService.LoginResult inviteAndSetPassword() {
    ArtistPortalAuthService.sendInvite(artist().Id);
    String token = lastEmailedToken();
    return ArtistPortalController.completeSetPassword(
      token,
      PASSWORD,
      'test-agent'
    );
  }

  static String lastEmailedToken() {
    System.assert(
      !ArtistPortalEmail.sentForTest.isEmpty(),
      'an email should have been sent'
    );
    String body = ArtistPortalEmail.sentForTest[
        ArtistPortalEmail.sentForTest.size() - 1
      ]
      .getPlainTextBody();
    return body.substringAfter('?setpw=').left(64);
  }

  // ---------------------------------------------------------------- hashing

  @IsTest
  static void hashing_roundTripsAndRejectsWrongOrMalformed() {
    String stored = ArtistPortalAuthService.hashPassword(PASSWORD, 'abcd', 50);
    System.assert(stored.startsWith('v1$50$abcd$'));
    System.assert(!stored.contains(PASSWORD), 'password must never be stored');
    System.assert(ArtistPortalAuthService.verifyPassword(PASSWORD, stored));
    System.assert(
      !ArtistPortalAuthService.verifyPassword('wrong password!', stored)
    );
    System.assert(!ArtistPortalAuthService.verifyPassword(PASSWORD, 'garbage'));
    System.assert(!ArtistPortalAuthService.verifyPassword(null, stored));
    System.assertNotEquals(
      ArtistPortalAuthService.hashPassword(PASSWORD, 'salt1', 50),
      ArtistPortalAuthService.hashPassword(PASSWORD, 'salt2', 50),
      'salt must change the hash'
    );
  }

  // ---------------------------------------------------------------- invite / set password / login

  @IsTest
  static void invite_setPassword_thenLogin() {
    Test.startTest();
    ArtistPortalAuthService.sendInvite(artist().Id);
    String token = lastEmailedToken();
    Messaging.SingleEmailMessage mail = ArtistPortalEmail.sentForTest[0];
    System.assertEquals(USERNAME, mail.getToAddresses()[0]);
    System.assert(mail.getSubject().contains('invite'));

    ArtistPortalAuthService.LinkInfo info = ArtistPortalController.checkSetPasswordLink(
      token
    );
    System.assertEquals('Portal Artist', info.artistName);
    System.assertEquals('Invite', info.linkType);

    try {
      ArtistPortalController.completeSetPassword(token, 'short', 'ua');
      System.assert(false, 'short password should be rejected');
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('at least'));
    }

    ArtistPortalAuthService.LoginResult r = ArtistPortalController.completeSetPassword(
      token,
      PASSWORD,
      'ua'
    );
    System.assertEquals(64, r.sessionToken.length());
    System.assert(!r.isPreview);

    try {
      ArtistPortalController.checkSetPasswordLink(token);
      System.assert(false, 'link must be single-use');
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('expired'));
    }

    ArtistPortalAuthService.LoginResult login = ArtistPortalController.login(
      '  Portal.Artist@Example.com ',
      PASSWORD,
      'ua'
    );
    System.assertEquals('Portal Artist', login.artistName);
    Test.stopTest();

    Artist__c a = artist();
    System.assertNotEquals(null, a.Portal_Password_Hash__c);
    System.assert(!a.Portal_Password_Hash__c.contains(PASSWORD));
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Token_Hash__c = :token
        WITH SYSTEM_MODE
      ],
      'raw tokens must never be stored'
    );
  }

  @IsTest
  static void login_lockout_afterFiveFailures_andUnlock() {
    inviteAndSetPassword();
    Test.startTest();
    for (Integer i = 0; i < ArtistPortalAuthService.MAX_FAILED_ATTEMPTS; i++) {
      try {
        ArtistPortalController.login(USERNAME, 'wrong password ' + i, 'ua');
        System.assert(false);
      } catch (AuraHandledException e) {
        System.assertEquals(
          ArtistPortalAuthService.GENERIC_LOGIN_ERROR,
          e.getMessage()
        );
      }
    }
    System.assertNotEquals(null, artist().Portal_Locked_Until__c);
    try {
      ArtistPortalController.login(USERNAME, PASSWORD, 'ua');
      System.assert(
        false,
        'locked account must refuse even the right password'
      );
    } catch (AuraHandledException e) {
      System.assertEquals(
        ArtistPortalAuthService.GENERIC_LOGIN_ERROR,
        e.getMessage()
      );
    }
    ArtistPortalAdminController.unlock(artist().Id);
    System.assertNotEquals(
      null,
      ArtistPortalController.login(USERNAME, PASSWORD, 'ua').sessionToken
    );
    Test.stopTest();

    System.assertEquals(
      5,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Outcome__c = 'Wrong Password'
        WITH SYSTEM_MODE
      ]
    );
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Outcome__c = 'Locked Out'
        WITH SYSTEM_MODE
      ]
    );
  }

  @IsTest
  static void login_unknownUser_andNoPassword_areLoggedWithGenericError() {
    for (String u : new List<String>{ 'nobody@example.com', USERNAME }) {
      try {
        ArtistPortalController.login(u, PASSWORD, 'ua');
        System.assert(false);
      } catch (AuraHandledException e) {
        System.assertEquals(
          ArtistPortalAuthService.GENERIC_LOGIN_ERROR,
          e.getMessage()
        );
      }
    }
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Outcome__c = 'Unknown User' AND Artist__c = NULL
        WITH SYSTEM_MODE
      ]
    );
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Outcome__c = 'No Password Set'
        WITH SYSTEM_MODE
      ]
    );
  }

  @IsTest
  static void passwordReset_isSilent_andRateLimited() {
    inviteAndSetPassword();
    Integer before = ArtistPortalEmail.sentForTest.size();
    Test.startTest();
    ArtistPortalController.requestPasswordReset('nobody@example.com', 'ua'); // silent, no email
    for (Integer i = 0; i < 5; i++) {
      ArtistPortalController.requestPasswordReset(USERNAME, 'ua');
    }
    Test.stopTest();
    System.assertEquals(
      before + ArtistPortalAuthService.MAX_RESETS_PER_HOUR,
      ArtistPortalEmail.sentForTest.size()
    );
    System.assertEquals(
      2,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Outcome__c = 'Rate Limited'
        WITH SYSTEM_MODE
      ]
    );

    // The reset link logs out existing sessions when used.
    String token = lastEmailedToken();
    ArtistPortalAuthService.LoginResult r = ArtistPortalController.completeSetPassword(
      token,
      'a brand new password',
      'ua'
    );
    System.assertEquals(
      1,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Active__c = TRUE AND Type__c = 'Session'
        WITH SYSTEM_MODE
      ]
    );
    System.assertNotEquals(
      null,
      ArtistPortalController.getDashboard(r.sessionToken, false)
    );
  }

  @IsTest
  static void changePassword_logsOutOtherDevices_andLogoutEndsSession() {
    ArtistPortalAuthService.LoginResult first = inviteAndSetPassword();
    ArtistPortalAuthService.LoginResult second = ArtistPortalController.login(
      USERNAME,
      PASSWORD,
      'phone'
    );
    Test.startTest();
    try {
      ArtistPortalController.changePassword(
        second.sessionToken,
        'not my password',
        'new password 123'
      );
      System.assert(false);
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('current password'));
    }
    ArtistPortalController.changePassword(
      second.sessionToken,
      PASSWORD,
      'new password 123'
    );
    try {
      ArtistPortalController.getDashboard(first.sessionToken, false);
      System.assert(false, 'other device should be logged out');
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('expired'));
    }
    System.assertNotEquals(
      null,
      ArtistPortalController.getDashboard(second.sessionToken, false)
    );
    ArtistPortalController.logout(second.sessionToken);
    try {
      ArtistPortalController.getDashboard(second.sessionToken, false);
      System.assert(false, 'logged-out session must not work');
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('expired'));
    }
    Test.stopTest();
  }

  // ---------------------------------------------------------------- kill switch

  @IsTest
  static void killSwitch_blocksEveryEndpoint() {
    ArtistPortalAuthService.LoginResult r = inviteAndSetPassword();
    VocalEventsSettings__c s = VocalEventsSettings__c.getOrgDefaults();
    s.Artist_Portal_Enabled__c = false;
    update as system s;
    Integer blocked = 0;
    try {
      ArtistPortalController.login(USERNAME, PASSWORD, 'ua');
    } catch (AuraHandledException e) {
      blocked++;
    }
    try {
      ArtistPortalController.getDashboard(r.sessionToken, false);
    } catch (AuraHandledException e) {
      blocked++;
    }
    try {
      ArtistPortalController.requestDownload(r.sessionToken, null, 'ua');
    } catch (AuraHandledException e) {
      blocked++;
    }
    try {
      ArtistPortalController.checkSetPasswordLink('x');
    } catch (AuraHandledException e) {
      blocked++;
    }
    try {
      ArtistPortalController.requestPasswordReset(USERNAME, 'ua');
    } catch (AuraHandledException e) {
      blocked++;
    }
    try {
      ArtistPortalAdminController.sendInvite(artist().Id);
    } catch (AuraHandledException e) {
      blocked++;
    }
    System.assertEquals(6, blocked);
  }

  // ---------------------------------------------------------------- dashboard + files

  @IsTest
  static void dashboard_returnsOnlyThisArtistsData_withEstimates() {
    ArtistPortalAuthService.LoginResult r = inviteAndSetPassword();
    Test.startTest();
    ArtistPortalController.DashboardResponse first = ArtistPortalController.getDashboard(
      r.sessionToken,
      true
    );
    for (ArtistPortalDataService.Booking b : first.data.bookings) {
      System.assertEquals(
        null,
        b.callsheet,
        'file index is empty until the refresh event has run'
      );
    }
    Test.getEventBus().deliver(); // refresh event -> ArtistPortalFileService.refreshFiles
    Test.stopTest();
    ArtistPortalDataService.Dashboard d = ArtistPortalController.getDashboard(
        r.sessionToken,
        false
      )
      .data;
    System.assertEquals('Portal Artist', d.artist.name);
    System.assertEquals(2, d.bookings.size(), 'only this artist\'s bookings');
    System.assertEquals(1, d.payments.size());
    System.assert(d.stages.contains('Confirmed'));

    Integer withCallsheet = 0;
    for (ArtistPortalDataService.Booking b : d.bookings) {
      if (b.callsheet != null) {
        withCallsheet++;
        System.assert(b.callsheet.title.startsWith('Callsheet'));
      }
      System.assertEquals(
        b.performanceFee -
          b.expenses -
          b.vocalEventsCommission -
          b.recordCompanyCommission,
        b.net
      );
    }
    System.assertEquals(
      1,
      withCallsheet,
      'docx and contract files are not callsheets'
    );
  }

  @IsTest
  static void commissionMaths_matchesStatement() {
    ArtistPortalDataService.ArtistInfo info = new ArtistPortalDataService.ArtistInfo();
    info.commissionPercent = 20;
    info.recordCompanyCommissionPercent = 10;
    info.commissionBeforeExpenses = false;
    Booking_Form__c b = (Booking_Form__c) JSON.deserialize(
      '{"attributes":{"type":"Booking_Form__c"},"Performance_Fee__c":10000,"Artist_Expenses__c":1000,"Artist_Travel_Costs__c":500}',
      Booking_Form__c.class
    );
    ArtistPortalDataService.Booking dto = ArtistPortalDataService.toBooking(
      b,
      info
    );
    System.assertEquals(1800, dto.vocalEventsCommission); // (10000 - 1000) * 20%
    System.assertEquals(900, dto.recordCompanyCommission); // (10000 - 1000) * 10%
    System.assertEquals(6300, dto.net); // 10000 - 1000 - 1800 - 900
    System.assertEquals(500, dto.travelFee);
    info.commissionBeforeExpenses = true;
    System.assertEquals(
      2000,
      ArtistPortalDataService.toBooking(b, info).vocalEventsCommission
    );
  }

  @IsTest
  static void bookingDetail_mapsVenueAccommodationAndFlights() {
    ArtistPortalDataService.ArtistInfo info = new ArtistPortalDataService.ArtistInfo();
    info.commissionBeforeExpenses = false;
    Booking_Form__c b = (Booking_Form__c) JSON.deserialize(
      '{"attributes":{"type":"Booking_Form__c"},' +
        '"Performance_Duration__c":"Other","Performance_Duration_Other__c":"2 x 45 min",' +
        '"Venue__r":{"attributes":{"type":"Venue__c"},"Name":"Town Hall","Address__Street__s":"1 Main Rd","Address__City__s":"Klerksdorp",' +
        '"Google_Maps_Link_to_Venue__c":"See https://maps.google.com/?q=hall here"},' +
        '"Accommodation__r":{"attributes":{"type":"Accommodation__c"},"Name":"Guest Lodge","Address__City__s":"Klerksdorp"},' +
        '"Flights__r":{"attributes":{"type":"Flight__c"},"Airline_Outbound__c":"FlySafair","Flight_Number_Outbound__c":"FA123",' +
        '"Departing_Time_Outbound__c":"2026-12-10T06:00:00.000Z","Ground_Travel__c":"Shuttle"}}',
      Booking_Form__c.class
    );
    ArtistPortalDataService.Booking dto = ArtistPortalDataService.toBooking(
      b,
      info
    );
    System.assertEquals('2 x 45 min', dto.performanceDuration);
    System.assertEquals('Town Hall', dto.venueName);
    System.assertEquals('1 Main Rd, Klerksdorp', dto.venueAddress);
    System.assertEquals('https://maps.google.com/?q=hall', dto.venueMapUrl);
    System.assertEquals('Guest Lodge', dto.accommodationName);
    System.assertEquals('FA123', dto.outboundFlight.flightNumber);
    System.assertEquals(null, dto.inboundFlight);
    System.assertEquals('Shuttle', dto.groundTravel);
  }

  static Id docId(String title, String ext) {
    return [
      SELECT ContentDocumentId
      FROM ContentVersion
      WHERE Title = :title AND FileExtension = :ext
      WITH SYSTEM_MODE
    ]
    .ContentDocumentId;
  }

  static Set<Id> artistIds() {
    return new Map<Id, Artist__c>([SELECT Id FROM Artist__c WITH SYSTEM_MODE])
      .keySet();
  }

  @IsTest
  static void fileIndex_includesOnlyCallsheetPdfs_andDropsStaleRows() {
    Id artistId = artist().Id;
    ArtistPortalFileService.refreshFiles(new Set<Id>{ artistId });
    List<Artist_Portal_File__c> rows = [
      SELECT Kind__c, Content_Document_Id__c
      FROM Artist_Portal_File__c
      WHERE Artist__c = :artistId
      WITH SYSTEM_MODE
    ];
    System.assertEquals(
      1,
      rows.size(),
      'only the callsheet PDF, not the docx or contract'
    );
    System.assertEquals('Callsheet', rows[0].Kind__c);
    System.assertEquals(
      docId('Callsheet - Portal Artist Klerksdorp', 'pdf'),
      rows[0].Content_Document_Id__c
    );

    delete as system [
      SELECT Id
      FROM ContentDocument
      WHERE Id = :rows[0].Content_Document_Id__c
      WITH SYSTEM_MODE
    ];
    ArtistPortalFileService.refreshFiles(new Set<Id>{ artistId });
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM Artist_Portal_File__c
        WHERE Artist__c = :artistId
        WITH SYSTEM_MODE
      ]
    );

    System.assert(
      ArtistPortalFileService.isPortalFile(
        'Statement',
        'Artist Statement - X - 2026-11-01 to 2026-11-30',
        'PDF'
      )
    );
    System.assert(
      !ArtistPortalFileService.isPortalFile('Statement', 'Callsheet - X', 'pdf')
    );
    System.assert(
      !ArtistPortalFileService.isPortalFile(
        'Callsheet',
        'callsheetimage',
        'png'
      )
    );
    System.assert(
      ArtistPortalFileService.isPortalFile(
        'Callsheet',
        '  CALLSHEET Prop Centurion',
        'pdf'
      )
    );
  }

  @IsTest
  static void download_preparesShortLivedLink_forOwnCallsheetOnly() {
    ArtistPortalAuthService.LoginResult r = inviteAndSetPassword();
    ArtistPortalFileService.refreshFiles(artistIds());
    Id own = docId('Callsheet - Portal Artist Klerksdorp', 'pdf');
    Id contract = docId('CONTRACT - Portal Artist Klerksdorp', 'pdf');
    Id others = docId('Callsheet - Other Artist', 'pdf');

    Test.startTest();
    Id requestId = ArtistPortalController.requestDownload(
      r.sessionToken,
      own,
      'ua'
    );
    System.assertEquals(
      'Pending',
      ArtistPortalController.getDownloadStatus(r.sessionToken, requestId).status
    );
    for (Id refused : new List<Id>{ contract, others }) {
      try {
        ArtistPortalController.requestDownload(r.sessionToken, refused, 'ua');
        System.assert(false, 'file should be refused');
      } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('not available'));
      }
    }
    Test.getEventBus().deliver(); // download event -> ArtistPortalFileService.prepareDownloads
    Test.stopTest();

    ArtistPortalFileService.DownloadStatus st = ArtistPortalController.getDownloadStatus(
      r.sessionToken,
      requestId
    );
    Artist_Portal_Session__c row = [
      SELECT Content_Distribution_Id__c, Expires_At__c, Outcome__c, Detail__c
      FROM Artist_Portal_Session__c
      WHERE Id = :requestId
      WITH SYSTEM_MODE
    ];
    System.assertEquals('Success', st.status, String.valueOf(row));
    ContentDistribution link = [
      SELECT ExpiryDate, PreferencesExpires, PreferencesPasswordRequired
      FROM ContentDistribution
      WHERE Id = :row.Content_Distribution_Id__c
      WITH SYSTEM_MODE
    ];
    System.assert(link.PreferencesExpires);
    System.assert(
      link.ExpiryDate <=
      Datetime.now().addMinutes(ArtistPortalFileService.LINK_MINUTES)
    );

    // Another artist's session cannot read this request.
    ArtistPortalAuthService.LoginResult other = ArtistPortalAuthService.createPreview(
      [
        SELECT Id
        FROM Artist__c
        WHERE Google_Calendar_Id__c = 'other.artist@example.com'
        WITH SYSTEM_MODE
      ]
      .Id
    );
    System.assertEquals(
      'Failed',
      ArtistPortalController.getDownloadStatus(other.sessionToken, requestId)
        .status
    );

    // Once expired the link is deleted.
    row.Expires_At__c = Datetime.now().addMinutes(-1);
    update as system row;
    ArtistPortalSessionCleanup.run();
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM ContentDistribution
        WHERE Id = :link.Id
        WITH SYSTEM_MODE
      ]
    );
    System.assertEquals(
      'Failed',
      ArtistPortalController.getDownloadStatus(r.sessionToken, requestId).status
    );
  }

  @IsTest
  static void download_failsCleanly_whenFileRemovedAfterIndexing() {
    ArtistPortalAuthService.LoginResult r = inviteAndSetPassword();
    ArtistPortalFileService.refreshFiles(artistIds());
    Id own = docId('Callsheet - Portal Artist Klerksdorp', 'pdf');
    Test.startTest();
    Id requestId = ArtistPortalController.requestDownload(
      r.sessionToken,
      own,
      'ua'
    );
    delete as system [
      SELECT Id
      FROM ContentDocument
      WHERE Id = :own
      WITH SYSTEM_MODE
    ];
    Test.getEventBus().deliver();
    Test.stopTest();
    ArtistPortalFileService.DownloadStatus st = ArtistPortalController.getDownloadStatus(
      r.sessionToken,
      requestId
    );
    System.assertEquals('Failed', st.status);
    System.assert(st.message.contains('not available'));
  }

  @IsTest
  static void invalidSession_isRefused() {
    for (
      String t : new List<String>{
        null,
        '',
        'abc',
        ArtistPortalAuthService.randomHex(32)
      }
    ) {
      try {
        ArtistPortalController.getDashboard(t, false);
        System.assert(false);
      } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('expired'));
      }
    }
  }

  @IsTest
  static void guestUser_canUseThePortal() {
    List<User> guests = [
      SELECT Id
      FROM User
      WHERE Name = 'Portal Site Guest User' AND IsActive = TRUE
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    if (guests.isEmpty()) {
      return; // org without the Portal site
    }
    // As in production: the guest user has the Artist Portal Guest permission set.
    List<PermissionSet> ps = [
      SELECT Id
      FROM PermissionSet
      WHERE Name = 'Artist_Portal_Guest'
      WITH SYSTEM_MODE
    ];
    if (
      !ps.isEmpty() &&
      [
        SELECT COUNT()
        FROM PermissionSetAssignment
        WHERE AssigneeId = :guests[0].Id AND PermissionSetId = :ps[0].Id
        WITH SYSTEM_MODE
      ] == 0
    ) {
      System.runAs(new User(Id = UserInfo.getUserId())) {
        insert as system new PermissionSetAssignment(
          AssigneeId = guests[0].Id,
          PermissionSetId = ps[0].Id
        );
      }
    }
    inviteAndSetPassword();
    ArtistPortalFileService.refreshFiles(artistIds()); // in production this runs as admin via the event
    Id ownCallsheet = docId('Callsheet - Portal Artist Klerksdorp', 'pdf');
    String token;
    Id requestId;
    Test.startTest();
    System.runAs(guests[0]) {
      token = ArtistPortalAuthService.login(USERNAME, PASSWORD, 'guest')
        .sessionToken;
      ArtistPortalAuthService.ArtistContext ctx = ArtistPortalAuthService.resolveSession(
        token
      );
      ArtistPortalDataService.Dashboard d = ArtistPortalDataService.getDashboard(
        ctx.artistId
      );
      System.assertEquals(2, d.bookings.size());
      Integer withCallsheet = 0;
      for (ArtistPortalDataService.Booking b : d.bookings) {
        withCallsheet += b.callsheet == null ? 0 : 1;
      }
      System.assertEquals(
        1,
        withCallsheet,
        'guest sees callsheets via the file index'
      );
      ArtistPortalFileService.requestRefresh(ctx.artistId);
      requestId = ArtistPortalFileService.requestDownload(
        ctx,
        ownCallsheet,
        'guest'
      );
    }
    Test.getEventBus().deliver();
    Test.stopTest();
    System.runAs(guests[0]) {
      ArtistPortalAuthService.ArtistContext ctx = ArtistPortalAuthService.resolveSession(
        token
      );
      System.assertEquals(
        'Success',
        ArtistPortalFileService.downloadStatus(ctx.artistId, requestId).status
      );
    }
  }

  // ---------------------------------------------------------------- admin panel

  @IsTest
  static void admin_statusPreviewAndRevoke() {
    inviteAndSetPassword();
    Id artistId = artist().Id;
    Test.startTest();
    ArtistPortalAdminController.Status s = ArtistPortalAdminController.getStatus(
      artistId
    );
    System.assert(s.eligible);
    System.assert(s.passwordSet);
    System.assertEquals(1, s.activeSessions);
    System.assertEquals(USERNAME, s.username);

    String url = ArtistPortalAdminController.createPreview(artistId);
    System.assert(
      url.startsWith(
        'https://example.my.site.com/portal/s/artist-page?preview='
      )
    );
    String previewToken = url.substringAfter('?preview=');
    ArtistPortalController.DashboardResponse resp = ArtistPortalController.getDashboard(
      previewToken,
      false
    );
    System.assert(resp.isPreview);
    try {
      ArtistPortalController.changePassword(
        previewToken,
        PASSWORD,
        'whatever 12345'
      );
      System.assert(false, 'preview must be read only');
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('preview'));
    }

    ArtistPortalAdminController.sendInvite(artistId); // password exists -> reset email
    System.assert(
      ArtistPortalEmail.sentForTest[ArtistPortalEmail.sentForTest.size() - 1]
        .getSubject()
        .contains('Reset')
    );

    ArtistPortalAdminController.revokeAll(artistId);
    Test.stopTest();
    System.assertEquals(
      0,
      [
        SELECT COUNT()
        FROM Artist_Portal_Session__c
        WHERE Artist__c = :artistId AND Active__c = TRUE
        WITH SYSTEM_MODE
      ]
    );
  }

  @IsTest
  static void admin_inviteRequiresCalendarId() {
    Artist__c a = artist();
    a.Google_Calendar_Id__c = null;
    update as system a;
    try {
      ArtistPortalAdminController.sendInvite(a.Id);
      System.assert(false);
    } catch (AuraHandledException e) {
      System.assert(e.getMessage().contains('Google Calendar Id'));
    }
    System.assert(!ArtistPortalAdminController.getStatus(a.Id).eligible);
  }

  // ---------------------------------------------------------------- misc

  @IsTest
  static void cleanup_deletesOnlyOldRecords() {
    Artist_Portal_Session__c oldRow = new Artist_Portal_Session__c(
      Type__c = 'Login Attempt',
      Outcome__c = 'Unknown User'
    );
    Artist_Portal_Session__c newRow = new Artist_Portal_Session__c(
      Type__c = 'Login Attempt',
      Outcome__c = 'Unknown User'
    );
    insert as system new List<Artist_Portal_Session__c>{ oldRow, newRow };
    Test.setCreatedDate(oldRow.Id, Datetime.now().addMonths(-13));
    Test.startTest();
    new ArtistPortalSessionCleanup().execute(null);
    Test.stopTest();
    System.assertEquals(
      1,
      [SELECT COUNT() FROM Artist_Portal_Session__c WITH SYSTEM_MODE]
    );
  }

  @IsTest
  static void firstUrl_extractsLink() {
    System.assertEquals(
      'https://maps.google.com/?q=1',
      ArtistPortalDataService.firstUrl(
        'Map: https://maps.google.com/?q=1 thanks'
      )
    );
    System.assertEquals(null, ArtistPortalDataService.firstUrl('no link'));
    System.assertEquals(null, ArtistPortalDataService.firstUrl(null));
  }

  /**
   * The read-only guarantee: the data service must contain no DML or Database calls.
   * If this fails, someone added a write to the class artists' data flows through. Move it out.
   */
  @IsTest
  static void dataService_containsNoWrites() {
    String body = [
      SELECT Body
      FROM ApexClass
      WHERE Name = 'ArtistPortalDataService'
      WITH SYSTEM_MODE
      LIMIT 1
    ]
    .Body;
    String code = body.replaceAll('(?s)/\\*.*?\\*/', '')
      .replaceAll('//[^\\n]*', '')
      .replaceAll('\'(?:[^\'\\\\]|\\\\.)*\'', '\'\'');
    Matcher m = Pattern.compile(
        '(?i)\\b(insert|update|upsert|delete|undelete|merge)\\s+[a-z_(\\[]|\\bDatabase\\s*\\.|\\bEventBus\\s*\\.|\\bMessaging\\s*\\.|\\bHttp\\b'
      )
      .matcher(code);
    Boolean found = m.find();
    System.assert(
      !found,
      'ArtistPortalDataService must stay read-only, found: ' +
      (found ? m.group() : '')
    );
  }
}

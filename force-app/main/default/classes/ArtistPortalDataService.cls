/**
 * Artist Portal data: READ ONLY.
 *
 * This class must never write data. It contains SOQL queries only: no DML statements and no
 * Database methods. ArtistPortalTest fails the build if any are added. All writes belong in
 * ArtistPortalAuthService, which only ever touches login/session data.
 *
 * Every method takes an artist Id that ArtistPortalController has already resolved from a valid
 * session, and every query is filtered by that Id, so an artist can only ever see their own data.
 * File references come from the Artist_Portal_File__c index (guest users cannot see Files directly;
 * see ArtistPortalFileService).
 * Runs without sharing because the site guest user has no object access.
 */
public without sharing class ArtistPortalDataService {
  static final Integer MAX_BOOKINGS = 2000;

  public class ArtistInfo {
    @AuraEnabled
    public String name;
    @AuraEnabled
    public String imageUrl;
    @AuraEnabled
    public Decimal commissionPercent;
    @AuraEnabled
    public Decimal recordCompanyCommissionPercent;
    @AuraEnabled
    public String recordCompany;
    @AuraEnabled
    public Boolean commissionBeforeExpenses;
  }

  public class FileRef {
    @AuraEnabled
    public Id contentDocumentId;
    @AuraEnabled
    public String title;
    @AuraEnabled
    public Datetime createdDate;
  }

  public class Flight {
    @AuraEnabled
    public String airline;
    @AuraEnabled
    public String flightNumber;
    @AuraEnabled
    public String departingFrom;
    @AuraEnabled
    public String landingAt;
    @AuraEnabled
    public Datetime departs;
    @AuraEnabled
    public Datetime lands;
    @AuraEnabled
    public String bookingReference;
  }

  public class Booking {
    @AuraEnabled
    public Id id;
    @AuraEnabled
    public String name;
    @AuraEnabled
    public Date performanceDate;
    @AuraEnabled
    public Date endDate;
    @AuraEnabled
    public String dayOfWeek;
    @AuraEnabled
    public String stage;
    @AuraEnabled
    public String town;
    @AuraEnabled
    public String venueName;
    @AuraEnabled
    public String venueAddress;
    @AuraEnabled
    public String venueMapUrl;
    @AuraEnabled
    public String typeOfVenue;
    @AuraEnabled
    public String publicOrPrivate;
    @AuraEnabled
    public String natureOfFunction;
    @AuraEnabled
    public String multipleDates;
    @AuraEnabled
    public String bandOrSolo;
    @AuraEnabled
    public String performanceDuration;
    @AuraEnabled
    public String sets;
    @AuraEnabled
    public String callTime;
    @AuraEnabled
    public String soundcheckTime;
    @AuraEnabled
    public String doorsOpenTime;
    @AuraEnabled
    public String eventStartTime;
    @AuraEnabled
    public String performanceTime;
    @AuraEnabled
    public String leaveBy;
    @AuraEnabled
    public String travellingBy;
    @AuraEnabled
    public String drivingWith;
    @AuraEnabled
    public String accommodationName;
    @AuraEnabled
    public String accommodationAddress;
    @AuraEnabled
    public String accommodationMapUrl;
    @AuraEnabled
    public String accommodationCheckIn;
    @AuraEnabled
    public String breakfastIncluded;
    @AuraEnabled
    public String meals;
    @AuraEnabled
    public Flight outboundFlight;
    @AuraEnabled
    public Flight inboundFlight;
    @AuraEnabled
    public String groundTravel;
    // Money (estimate, mirrors the Artist Statement maths)
    @AuraEnabled
    public Decimal performanceFee;
    @AuraEnabled
    public Decimal travelFee;
    @AuraEnabled
    public Decimal expenses;
    @AuraEnabled
    public Decimal vocalEventsCommission;
    @AuraEnabled
    public Decimal recordCompanyCommission;
    @AuraEnabled
    public Decimal net;
    @AuraEnabled
    public FileRef callsheet;
  }

  public class Payment {
    @AuraEnabled
    public String name;
    @AuraEnabled
    public Decimal amount;
    @AuraEnabled
    public Date paymentDate;
    @AuraEnabled
    public String description;
  }

  public class Statement {
    @AuraEnabled
    public Date startDate;
    @AuraEnabled
    public Date endDate;
    @AuraEnabled
    public FileRef pdf;
  }

  public class Dashboard {
    @AuraEnabled
    public ArtistInfo artist;
    @AuraEnabled
    public List<Booking> bookings = new List<Booking>();
    @AuraEnabled
    public List<Payment> payments = new List<Payment>();
    @AuraEnabled
    public List<Statement> statements = new List<Statement>();
    @AuraEnabled
    public List<String> stages = new List<String>();
    @AuraEnabled
    public Date today;
  }

  // ------------------------------------------------------------------------------------------

  public static Dashboard getDashboard(Id artistId) {
    Artist__c a = [
      SELECT
        Name,
        Artist_Image_URL__c,
        Commission__c,
        Record_Company_Commission__c,
        Record_Company__c,
        Commission_Before_Expenses__c
      FROM Artist__c
      WHERE Id = :artistId
      WITH SYSTEM_MODE
    ];
    Dashboard d = new Dashboard();
    d.today = Date.today();
    d.artist = new ArtistInfo();
    d.artist.name = a.Name;
    d.artist.imageUrl = a.Artist_Image_URL__c;
    d.artist.commissionPercent = nz(a.Commission__c);
    d.artist.recordCompanyCommissionPercent = nz(
      a.Record_Company_Commission__c
    );
    d.artist.recordCompany = a.Record_Company__c;
    d.artist.commissionBeforeExpenses = a.Commission_Before_Expenses__c == true;

    for (
      Schema.PicklistEntry pe : Booking_Form__c.Stage__c.getDescribe()
        .getPicklistValues()
    ) {
      if (pe.isActive()) {
        d.stages.add(pe.getValue());
      }
    }

    List<Booking_Form__c> rows = [
      SELECT
        Id,
        Name,
        Date_of_Performance__c,
        End_Date__c,
        Day_of_the_Week__c,
        Stage__c,
        Town_Name__c,
        Venue__r.Name,
        Venue__r.Address__Street__s,
        Venue__r.Address__City__s,
        Venue__r.Address__PostalCode__s,
        Venue__r.Google_Maps_Link_to_Venue__c,
        Type_of_Venue__c,
        Public_or_Private__c,
        Nature_of_Function__c,
        Multiple_Performance_Dates__c,
        Band_or_Solo__c,
        Performance_Duration__c,
        Performance_Duration_Other__c,
        Sets__c,
        Artist_Call_Time__c,
        Time_of_soundcheck__c,
        Time_doors_open__c,
        Event_Start_Time__c,
        Time_of_Performance__c,
        Leave_By__c,
        Travelling_By__c,
        Driving_with__c,
        Accommodation__r.Name,
        Accommodation__r.Address__Street__s,
        Accommodation__r.Address__City__s,
        Accommodation__r.Address__PostalCode__s,
        Accommodation__r.Google_Maps_Link_to_Location__c,
        Accommodation_Check_in_Time__c,
        Is_breakfast_incuded__c,
        Meals__c,
        Flights__r.Airline_Outbound__c,
        Flights__r.Flight_Number_Outbound__c,
        Flights__r.Departing_From_Outbound__c,
        Flights__r.Landing_at_Outbound__c,
        Flights__r.Departing_Time_Outbound__c,
        Flights__r.Landing_Time_Outbound__c,
        Flights__r.Booking_Reference_Outbound__c,
        Flights__r.Airline_Inbound__c,
        Flights__r.Flight_Number_Inbound__c,
        Flights__r.Departing_From_Inbound__c,
        Flights__r.Landing_at_Inbound__c,
        Flights__r.Departing_Time_Inbound__c,
        Flights__r.Landing_Time_Inbound__c,
        Flights__r.Booking_Reference_Inbound__c,
        Flights__r.Ground_Travel__c,
        Performance_Fee__c,
        Artist_Travel_Costs__c,
        Artist_Expenses__c
      FROM Booking_Form__c
      WHERE Artist__c = :artistId
      WITH SYSTEM_MODE
      ORDER BY Date_of_Performance__c DESC NULLS LAST
      LIMIT :MAX_BOOKINGS
    ];

    Map<Id, FileRef> callsheets = newestFiles(
      artistId,
      ArtistPortalFileService.KIND_CALLSHEET
    );
    for (Booking_Form__c b : rows) {
      Booking dto = toBooking(b, d.artist);
      dto.callsheet = callsheets.get(b.Id);
      d.bookings.add(dto);
    }

    for (Payment_to_Artist__c p : [
      SELECT Name, Amount__c, Date_of_Payment__c, Description__c
      FROM Payment_to_Artist__c
      WHERE Artist__c = :artistId
      WITH SYSTEM_MODE
      ORDER BY Date_of_Payment__c DESC NULLS LAST
      LIMIT 2000
    ]) {
      Payment dto = new Payment();
      dto.name = p.Name;
      dto.amount = nz(p.Amount__c);
      dto.paymentDate = p.Date_of_Payment__c;
      dto.description = p.Description__c;
      d.payments.add(dto);
    }

    Map<Id, Artist_Statement__c> statements = new Map<Id, Artist_Statement__c>(
      [
        SELECT Id, Start_Date__c, End_Date__c
        FROM Artist_Statement__c
        WHERE Artist__c = :artistId
        WITH SYSTEM_MODE
        ORDER BY Start_Date__c DESC NULLS LAST
        LIMIT 500
      ]
    );
    Map<Id, FileRef> statementPdfs = newestFiles(
      artistId,
      ArtistPortalFileService.KIND_STATEMENT
    );
    for (Artist_Statement__c s : statements.values()) {
      FileRef pdf = statementPdfs.get(s.Id);
      if (pdf == null) {
        continue; // only statements that actually have a PDF are useful to the artist
      }
      Statement dto = new Statement();
      dto.startDate = s.Start_Date__c;
      dto.endDate = s.End_Date__c;
      dto.pdf = pdf;
      d.statements.add(dto);
    }
    return d;
  }

  /** Newest indexed PDF per booking (callsheets) or per statement. See ArtistPortalFileService. */
  static Map<Id, FileRef> newestFiles(Id artistId, String kind) {
    Map<Id, FileRef> result = new Map<Id, FileRef>();
    for (Artist_Portal_File__c f : [
      SELECT
        Name,
        Content_Document_Id__c,
        File_Created__c,
        Booking_Form__c,
        Artist_Statement__c
      FROM Artist_Portal_File__c
      WHERE Artist__c = :artistId AND Kind__c = :kind
      WITH SYSTEM_MODE
      ORDER BY File_Created__c DESC
      LIMIT 5000
    ]) {
      Id recordId = kind == ArtistPortalFileService.KIND_CALLSHEET
        ? f.Booking_Form__c
        : f.Artist_Statement__c;
      if (recordId == null || result.containsKey(recordId)) {
        continue; // ordered newest first, so the first one per record wins
      }
      FileRef ref = new FileRef();
      ref.contentDocumentId = f.Content_Document_Id__c;
      ref.title = f.Name;
      ref.createdDate = f.File_Created__c;
      result.put(recordId, ref);
    }
    return result;
  }

  @TestVisible
  static Booking toBooking(Booking_Form__c b, ArtistInfo artist) {
    Booking dto = new Booking();
    dto.id = b.Id;
    dto.name = b.Name;
    dto.performanceDate = b.Date_of_Performance__c;
    dto.endDate = b.End_Date__c;
    dto.dayOfWeek = b.Day_of_the_Week__c;
    dto.stage = b.Stage__c;
    dto.town = b.Town_Name__c;
    if (b.Venue__r != null) {
      dto.venueName = b.Venue__r.Name;
      dto.venueAddress = joinNonBlank(
        new List<String>{
          b.Venue__r.Address__Street__s,
          b.Venue__r.Address__City__s,
          b.Venue__r.Address__PostalCode__s
        }
      );
      dto.venueMapUrl = firstUrl(b.Venue__r.Google_Maps_Link_to_Venue__c);
    }
    dto.typeOfVenue = b.Type_of_Venue__c;
    dto.publicOrPrivate = b.Public_or_Private__c;
    dto.natureOfFunction = b.Nature_of_Function__c;
    dto.multipleDates = b.Multiple_Performance_Dates__c;
    dto.bandOrSolo = b.Band_or_Solo__c;
    dto.performanceDuration = b.Performance_Duration__c == 'Other' &&
      String.isNotBlank(b.Performance_Duration_Other__c)
      ? b.Performance_Duration_Other__c
      : b.Performance_Duration__c;
    dto.sets = b.Sets__c;
    dto.callTime = b.Artist_Call_Time__c;
    dto.soundcheckTime = b.Time_of_soundcheck__c;
    dto.doorsOpenTime = b.Time_doors_open__c;
    dto.eventStartTime = b.Event_Start_Time__c;
    dto.performanceTime = b.Time_of_Performance__c;
    dto.leaveBy = b.Leave_By__c;
    dto.travellingBy = b.Travelling_By__c;
    dto.drivingWith = b.Driving_with__c;
    if (b.Accommodation__r != null) {
      dto.accommodationName = b.Accommodation__r.Name;
      dto.accommodationAddress = joinNonBlank(
        new List<String>{
          b.Accommodation__r.Address__Street__s,
          b.Accommodation__r.Address__City__s,
          b.Accommodation__r.Address__PostalCode__s
        }
      );
      dto.accommodationMapUrl = firstUrl(
        b.Accommodation__r.Google_Maps_Link_to_Location__c
      );
    }
    dto.accommodationCheckIn = b.Accommodation_Check_in_Time__c;
    dto.breakfastIncluded = b.Is_breakfast_incuded__c;
    dto.meals = b.Meals__c;
    if (b.Flights__r != null) {
      Flight__c f = b.Flights__r;
      dto.outboundFlight = flight(
        f.Airline_Outbound__c,
        f.Flight_Number_Outbound__c,
        f.Departing_From_Outbound__c,
        f.Landing_at_Outbound__c,
        f.Departing_Time_Outbound__c,
        f.Landing_Time_Outbound__c,
        f.Booking_Reference_Outbound__c
      );
      dto.inboundFlight = flight(
        f.Airline_Inbound__c,
        f.Flight_Number_Inbound__c,
        f.Departing_From_Inbound__c,
        f.Landing_at_Inbound__c,
        f.Departing_Time_Inbound__c,
        f.Landing_Time_Inbound__c,
        f.Booking_Reference_Inbound__c
      );
      dto.groundTravel = f.Ground_Travel__c;
    }

    // Same maths as Artist_Statement_Line_Item__c, so the estimate matches the statement.
    Decimal perf = nz(b.Performance_Fee__c);
    Decimal exp = nz(b.Artist_Expenses__c);
    Decimal vePct = nz(artist.commissionPercent) / 100;
    Decimal rcPct = nz(artist.recordCompanyCommissionPercent) / 100;
    dto.performanceFee = perf;
    dto.travelFee = nz(b.Artist_Travel_Costs__c);
    dto.expenses = exp;
    dto.vocalEventsCommission = ((artist.commissionBeforeExpenses
        ? perf
        : perf - exp) * vePct)
      .setScale(2);
    dto.recordCompanyCommission = ((perf - exp) * rcPct).setScale(2);
    dto.net =
      perf -
      exp -
      dto.vocalEventsCommission -
      dto.recordCompanyCommission;
    return dto;
  }

  static Flight flight(
    String airline,
    String num,
    String fromAirport,
    String toAirport,
    Datetime departs,
    Datetime lands,
    String ref
  ) {
    if (String.isBlank(airline) && String.isBlank(num) && departs == null) {
      return null;
    }
    Flight f = new Flight();
    f.airline = airline;
    f.flightNumber = num;
    f.departingFrom = fromAirport;
    f.landingAt = toAirport;
    f.departs = departs;
    f.lands = lands;
    f.bookingReference = ref;
    return f;
  }

  /** The map link fields are long text and sometimes hold more than a URL; take the first http(s) link. */
  @TestVisible
  static String firstUrl(String raw) {
    if (String.isBlank(raw)) {
      return null;
    }
    Matcher m = Pattern.compile('https?://[^\\s"<>]+').matcher(raw);
    return m.find() ? m.group() : null;
  }

  static String joinNonBlank(List<String> parts) {
    List<String> kept = new List<String>();
    for (String p : parts) {
      if (String.isNotBlank(p)) {
        kept.add(p.trim());
      }
    }
    return kept.isEmpty() ? null : String.join(kept, ', ');
  }

  static Decimal nz(Decimal d) {
    return d == null ? 0 : d;
  }
}

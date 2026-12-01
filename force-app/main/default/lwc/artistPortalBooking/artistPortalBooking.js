import { LightningElement, api } from "lwc";
import {
  formatMoney,
  formatDateTime,
  formatDate,
  mapsUrl
} from "c/artistPortalUtils";

/** Read-only detail of one booking. Emits `back` and `download` (detail: { contentDocumentId }). */
export default class ArtistPortalBooking extends LightningElement {
  @api booking;

  get b() {
    return this.booking || {};
  }

  get dateRange() {
    const b = this.b;
    if (b.endDate && b.endDate !== b.performanceDate) {
      return `${formatDate(b.performanceDate, true)} – ${formatDate(b.endDate, true)}`;
    }
    return formatDate(b.performanceDate, true);
  }

  get times() {
    const b = this.b;
    return [
      { label: "Call time", value: b.callTime },
      { label: "Soundcheck", value: b.soundcheckTime },
      { label: "Doors open", value: b.doorsOpenTime },
      { label: "Event starts", value: b.eventStartTime },
      { label: "Performance", value: b.performanceTime },
      { label: "Leave by", value: b.leaveBy }
    ].filter((t) => t.value);
  }

  get hasTimes() {
    return this.times.length > 0;
  }

  get eventFacts() {
    const b = this.b;
    return [
      { label: "Performance length", value: b.performanceDuration },
      { label: "Sets", value: b.sets },
      { label: "Band or solo", value: b.bandOrSolo },
      { label: "Type of event", value: b.natureOfFunction },
      { label: "Venue type", value: b.typeOfVenue },
      { label: "Public or private", value: b.publicOrPrivate },
      { label: "Other dates", value: b.multipleDates }
    ].filter((f) => f.value);
  }

  get hasEventFacts() {
    return this.eventFacts.length > 0;
  }

  get venueMap() {
    const b = this.b;
    return mapsUrl(
      b.venueMapUrl,
      b.venueAddress,
      [b.venueName, b.town].filter(Boolean).join(", ")
    );
  }

  get travelFacts() {
    const b = this.b;
    return [
      { label: "Travelling by", value: b.travellingBy },
      { label: "Driving with", value: b.drivingWith },
      { label: "Ground travel", value: b.groundTravel }
    ].filter((f) => f.value);
  }

  get flights() {
    const b = this.b;
    return [
      { key: "out", label: "Outbound flight", f: b.outboundFlight },
      { key: "in", label: "Return flight", f: b.inboundFlight }
    ]
      .filter((x) => x.f)
      .map((x) => ({
        key: x.key,
        label: x.label,
        title: [x.f.airline, x.f.flightNumber].filter(Boolean).join(" "),
        route: [x.f.departingFrom, x.f.landingAt].filter(Boolean).join(" → "),
        departs: formatDateTime(x.f.departs),
        lands: formatDateTime(x.f.lands),
        reference: x.f.bookingReference
      }));
  }

  get hasTravel() {
    return this.travelFacts.length > 0 || this.flights.length > 0;
  }

  get hasAccommodation() {
    return !!this.b.accommodationName;
  }

  get accommodationMap() {
    const b = this.b;
    return mapsUrl(
      b.accommodationMapUrl,
      b.accommodationAddress,
      b.accommodationName
    );
  }

  get accommodationFacts() {
    const b = this.b;
    return [
      { label: "Check-in", value: b.accommodationCheckIn },
      { label: "Breakfast included", value: b.breakfastIncluded },
      { label: "Meals", value: b.meals }
    ].filter((f) => f.value);
  }

  get money() {
    const b = this.b;
    return {
      performanceFee: formatMoney(b.performanceFee),
      expenses: formatMoney(b.expenses),
      vocalEventsCommission: formatMoney(b.vocalEventsCommission),
      hasRecordCompany: (b.recordCompanyCommission || 0) > 0,
      recordCompanyCommission: formatMoney(b.recordCompanyCommission),
      net: formatMoney(b.net),
      travelFee: formatMoney(b.travelFee)
    };
  }

  get callsheetLabel() {
    return this.b.isDownloading
      ? "Preparing your PDF…"
      : "Download callsheet PDF";
  }

  handleBack() {
    this.dispatchEvent(new CustomEvent("back"));
  }

  handleCallsheet() {
    if (this.b.callsheet) {
      this.dispatchEvent(
        new CustomEvent("download", {
          detail: { contentDocumentId: this.b.callsheet.contentDocumentId }
        })
      );
    }
  }
}

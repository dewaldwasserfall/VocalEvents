import { LightningElement, api } from "lwc";
import requestDownload from "@salesforce/apex/ArtistPortalController.requestDownload";
import getDownloadStatus from "@salesforce/apex/ArtistPortalController.getDownloadStatus";
import {
  BOOKING_PERIODS,
  MONEY_PERIODS,
  NOT_YET_CONFIRMED,
  periodRange,
  inRange,
  moneyTotals,
  formatMoney,
  formatPercent,
  formatDate,
  parseDate,
  daysUntil,
  countdownLabel,
  stageClass,
  mapsUrl,
  errorMessage,
  isSessionError
} from "c/artistPortalUtils";

const POLL_MS = 1000;
const DEFAULT_STAGES = ["Confirmed"];
const STATEMENTS_PREVIEW = 5;
const POLL_ATTEMPTS = 30;
const MONTHS = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec"
];

/** Read-only dashboard. Shows data passed in by artistPortal; the only server call is downloading a PDF. */
export default class ArtistPortalDashboard extends LightningElement {
  @api sessionToken;
  @api isPreview = false;
  @api logoUrl;

  _data;
  selectedStages = [];

  bookingPeriod = "upcoming";
  bookingStart;
  bookingEnd;
  moneyPeriod = "thisMonth";
  moneyStart;
  moneyEnd;

  selectedBookingId;
  downloadingId;
  error;
  stagesInitialised = false;
  searchTerm = "";
  showAllStatements = false;

  bookingPeriodOptions = BOOKING_PERIODS;
  moneyPeriodOptions = MONEY_PERIODS;

  @api
  get data() {
    return this._data;
  }
  set data(value) {
    this._data = value;
    if (value && !this.stagesInitialised) {
      // Open on confirmed shows; fall back to every stage if "Confirmed" doesn't exist.
      const stages = value.stages || [];
      const defaults = DEFAULT_STAGES.filter((s) => stages.includes(s));
      this.selectedStages = defaults.length ? defaults : [...stages];
      this.stagesInitialised = true;
    }
  }

  // ------------------------------------------------------------------ header
  get artistName() {
    return this._data ? this._data.artist.name : "";
  }

  get today() {
    return this._data ? this._data.today : null;
  }

  // ------------------------------------------------------------------ next show
  get nextShow() {
    if (!this._data) {
      return null;
    }
    const upcoming = this._data.bookings
      .filter(
        (b) =>
          b.performanceDate &&
          b.performanceDate >= this.today &&
          b.stage === "Confirmed"
      )
      .sort((a, b) => (a.performanceDate < b.performanceDate ? -1 : 1));
    if (!upcoming.length) {
      return null;
    }
    const b = this.decorate(upcoming[0]);
    const days = daysUntil(b.performanceDate, this.today);
    const times = [
      { label: "Call time", value: b.callTime },
      { label: "Soundcheck", value: b.soundcheckTime },
      { label: "Doors open", value: b.doorsOpenTime },
      { label: "Performance", value: b.performanceTime },
      { label: "Leave by", value: b.leaveBy }
    ].filter((t) => t.value);
    return {
      ...b,
      countdown: countdownLabel(days),
      times,
      hasTimes: times.length > 0
    };
  }

  // ------------------------------------------------------------------ stage filter
  get stagePills() {
    const stages = this._data ? this._data.stages : [];
    return stages.map((s) => {
      const on = this.selectedStages.includes(s);
      return {
        value: s,
        label: s,
        pressed: on ? "true" : "false",
        cls: on ? "pill pill-on" : "pill"
      };
    });
  }

  toggleStage(event) {
    const stage = event.currentTarget.dataset.stage;
    this.selectedStages = this.selectedStages.includes(stage)
      ? this.selectedStages.filter((s) => s !== stage)
      : [...this.selectedStages, stage];
  }

  selectAllStages() {
    this.selectedStages = [...this._data.stages];
  }

  get showResetStages() {
    return (
      !!this._data && this.selectedStages.length !== this._data.stages.length
    );
  }

  // ------------------------------------------------------------------ bookings list
  handleBookingPeriod(event) {
    this.bookingPeriod = event.detail.value;
  }

  handleBookingDate(event) {
    this[event.target.dataset.field] = event.target.value;
  }

  get bookingCustom() {
    return this.bookingPeriod === "custom";
  }

  get filteredBookings() {
    if (!this._data) {
      return [];
    }
    // A search looks across all dates (the stage filter still applies).
    const words = this.searchWords;
    const range = words.length
      ? { start: null, end: null }
      : periodRange(
          this.bookingPeriod,
          this.today,
          this.bookingStart,
          this.bookingEnd
        );
    return this._data.bookings.filter(
      (b) =>
        this.selectedStages.includes(b.stage) &&
        (words.length
          ? this.matchesSearch(b, words)
          : inRange(b.performanceDate, range))
    );
  }

  // ------------------------------------------------------------------ search
  handleSearch(event) {
    this.searchTerm = event.target.value || "";
  }

  get searchWords() {
    return this.searchTerm.trim().toLowerCase().split(/\s+/).filter(Boolean);
  }

  get isSearching() {
    return this.searchWords.length > 0;
  }

  /** Every word must appear in the booking form name, town or venue (any order, any case). */
  matchesSearch(b, words) {
    const haystack = [b.name, b.town, b.venueName]
      .filter(Boolean)
      .join(" ")
      .toLowerCase();
    return words.every((w) => haystack.includes(w));
  }

  get emptyMessage() {
    return this.isSearching
      ? `No bookings match "${this.searchTerm.trim()}" in the selected stages.`
      : "No bookings match these filters.";
  }

  get upcomingBookings() {
    return this.filteredBookings
      .filter((b) => b.performanceDate && b.performanceDate >= this.today)
      .sort((a, b) => (a.performanceDate < b.performanceDate ? -1 : 1))
      .map((b) => this.decorate(b));
  }

  get pastBookings() {
    return this.filteredBookings
      .filter((b) => !b.performanceDate || b.performanceDate < this.today)
      .sort((a, b) => {
        return (a.performanceDate || "") > (b.performanceDate || "") ? -1 : 1;
      })
      .map((b) => this.decorate(b));
  }

  get hasUpcoming() {
    return this.upcomingBookings.length > 0;
  }

  get hasPast() {
    return this.pastBookings.length > 0;
  }

  get noBookings() {
    return !this.hasUpcoming && !this.hasPast;
  }

  get upcomingCount() {
    return this.upcomingBookings.length;
  }

  get pastCount() {
    return this.pastBookings.length;
  }

  decorate(b) {
    const d = parseDate(b.performanceDate);
    return {
      ...b,
      dayNumber: d ? d.getDate() : "–",
      monthShort: d ? MONTHS[d.getMonth()] : "",
      yearShort: d ? d.getFullYear() : "",
      dateLabel: formatDate(b.performanceDate, true),
      placeLabel:
        [b.town, b.venueName].filter(Boolean).join(" · ") ||
        "Venue to be confirmed",
      subLabel:
        this.isSearching && b.name
          ? `${formatDate(b.performanceDate, true)} · ${b.name}`
          : formatDate(b.performanceDate, true),
      stageCls: stageClass(b.stage),
      feeLabel: formatMoney(b.performanceFee),
      mapUrl: mapsUrl(
        b.venueMapUrl,
        b.venueAddress,
        [b.venueName, b.town].filter(Boolean).join(", ")
      ),
      hasCallsheet: !!b.callsheet,
      callsheetId: b.callsheet ? b.callsheet.contentDocumentId : null,
      isDownloading:
        !!b.callsheet && this.downloadingId === b.callsheet.contentDocumentId,
      callsheetButton:
        b.callsheet && this.downloadingId === b.callsheet.contentDocumentId
          ? "Preparing…"
          : "Callsheet PDF"
    };
  }

  openBooking(event) {
    this.selectedBookingId = event.currentTarget.dataset.id;
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  handleRowKey(event) {
    if (event.key === "Enter" || event.key === " ") {
      event.preventDefault();
      this.openBooking(event);
    }
  }

  closeBooking() {
    this.selectedBookingId = null;
  }

  get selectedBooking() {
    if (!this.selectedBookingId || !this._data) {
      return null;
    }
    const b = this._data.bookings.find((x) => x.id === this.selectedBookingId);
    return b ? this.decorate(b) : null;
  }

  // ------------------------------------------------------------------ money
  handleMoneyPeriod(event) {
    this.moneyPeriod = event.detail.value;
  }

  handleMoneyDate(event) {
    this[event.target.dataset.field] = event.target.value;
  }

  get moneyCustom() {
    return this.moneyPeriod === "custom";
  }

  get moneyRange() {
    return periodRange(
      this.moneyPeriod,
      this.today,
      this.moneyStart,
      this.moneyEnd
    );
  }

  get money() {
    if (!this._data) {
      return null;
    }
    const range = this.moneyRange;
    const bookings = this._data.bookings.filter(
      (b) =>
        this.selectedStages.includes(b.stage) &&
        inRange(b.performanceDate, range)
    );
    const t = moneyTotals(bookings);
    const a = this._data.artist;
    const hasRecordCompany =
      (a.recordCompanyCommissionPercent || 0) > 0 ||
      t.recordCompanyCommission > 0;
    return {
      count: t.count,
      hasBookings: t.count > 0,
      performanceFee: formatMoney(t.performanceFee),
      travelFee: formatMoney(t.travelFee),
      expenses: formatMoney(t.expenses),
      vePercent: formatPercent(a.commissionPercent),
      veBasis: a.commissionBeforeExpenses
        ? "of performance fees"
        : "of performance fees less expenses",
      vocalEventsCommission: formatMoney(t.vocalEventsCommission),
      hasRecordCompany,
      recordCompanyName: a.recordCompany || "Record company",
      rcPercent: formatPercent(a.recordCompanyCommissionPercent),
      recordCompanyCommission: formatMoney(t.recordCompanyCommission),
      net: formatMoney(t.net),
      netPlusTravel: formatMoney(t.net + t.travelFee),
      hasUnconfirmed: t.unconfirmedCount > 0,
      unconfirmedLabel: `Includes ${t.unconfirmedCount} booking${t.unconfirmedCount === 1 ? "" : "s"} not yet confirmed (${NOT_YET_CONFIRMED.join(" / ")}), worth ${formatMoney(t.unconfirmedNet)} net.`
    };
  }

  get periodPayments() {
    if (!this._data) {
      return [];
    }
    const range = this.moneyRange;
    return this._data.payments
      .filter((p) => inRange(p.paymentDate, range))
      .map((p, i) => ({
        key: `${p.paymentDate}-${i}`,
        name: p.name,
        description:
          p.description && p.description !== p.name ? p.description : null,
        dateLabel: formatDate(p.paymentDate),
        amountLabel: formatMoney(p.amount)
      }));
  }

  get hasPayments() {
    return this.periodPayments.length > 0;
  }

  get paymentsTotal() {
    const range = this.moneyRange;
    const total = this._data
      ? this._data.payments
          .filter((p) => inRange(p.paymentDate, range))
          .reduce((s, p) => s + (p.amount || 0), 0)
      : 0;
    return formatMoney(total);
  }

  // ------------------------------------------------------------------ statements
  get statements() {
    if (!this._data) {
      return [];
    }
    return [...this._data.statements]
      .sort((a, b) => ((a.startDate || "") > (b.startDate || "") ? -1 : 1))
      .map((s) => ({
        id: s.pdf.contentDocumentId,
        label: `${formatDate(s.startDate)} – ${formatDate(s.endDate)}`,
        title: s.pdf.title,
        isDownloading: this.downloadingId === s.pdf.contentDocumentId,
        buttonLabel:
          this.downloadingId === s.pdf.contentDocumentId ? "Preparing…" : "PDF"
      }));
  }

  get hasStatements() {
    return this.statements.length > 0;
  }

  get visibleStatements() {
    return this.showAllStatements
      ? this.statements
      : this.statements.slice(0, STATEMENTS_PREVIEW);
  }

  get hasMoreStatements() {
    return this.statements.length > STATEMENTS_PREVIEW;
  }

  get statementsToggleLabel() {
    return this.showAllStatements
      ? "Show fewer"
      : `Show all ${this.statements.length} statements`;
  }

  toggleStatements() {
    this.showAllStatements = !this.showAllStatements;
  }

  // ------------------------------------------------------------------ actions
  /**
   * Files are prepared in the background (the portal can't read Salesforce Files directly): ask for a
   * download, poll until a short-lived link is ready, then send the browser to it.
   */
  async handleDownload(event) {
    event.stopPropagation();
    const docId =
      event.detail && event.detail.contentDocumentId
        ? event.detail.contentDocumentId
        : event.currentTarget.dataset.doc;
    if (!docId || this.downloadingId) {
      return;
    }
    this.downloadingId = docId;
    this.error = null;
    try {
      const requestId = await requestDownload({
        sessionToken: this.sessionToken,
        contentDocumentId: docId,
        userAgent: (navigator.userAgent || "").substring(0, 255)
      });
      const status = await this.waitForLink(requestId);
      if (status.status === "Success" && status.url) {
        window.location.assign(status.url);
      } else {
        this.error =
          status.message || "The file could not be prepared. Please try again.";
      }
    } catch (e) {
      if (isSessionError(e)) {
        this.dispatchEvent(new CustomEvent("sessionexpired"));
        return;
      }
      this.error = errorMessage(e);
    } finally {
      this.downloadingId = null;
    }
  }

  async waitForLink(requestId) {
    for (let i = 0; i < POLL_ATTEMPTS; i++) {
      // eslint-disable-next-line no-await-in-loop
      await new Promise((resolve) => {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(resolve, POLL_MS);
      });
      // eslint-disable-next-line no-await-in-loop
      const status = await getDownloadStatus({
        sessionToken: this.sessionToken,
        requestId
      });
      if (status.status !== "Pending") {
        return status;
      }
    }
    return {
      status: "Failed",
      message:
        "Preparing the file is taking longer than usual. Please try again in a minute."
    };
  }

  stop(event) {
    event.stopPropagation();
  }

  handleLogout() {
    this.dispatchEvent(new CustomEvent("logout"));
  }

  handleChangePassword() {
    this.dispatchEvent(new CustomEvent("changepassword"));
  }

  dismissError() {
    this.error = null;
  }
}

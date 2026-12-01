/**
 * Shared helpers for the Artist Portal components: date presets, filtering, money totals,
 * formatting and file download. No Salesforce calls here.
 */

export const NOT_YET_CONFIRMED = ["New", "Contract Form Sent"];
export const EXCLUDED_FROM_TOTALS = ["Cancelled"];

export const BOOKING_PERIODS = [
  { label: "Upcoming", value: "upcoming" },
  { label: "Past shows", value: "past" },
  { label: "This month", value: "thisMonth" },
  { label: "Last month", value: "lastMonth" },
  { label: "This year", value: "thisYear" },
  { label: "All", value: "all" },
  { label: "Custom range", value: "custom" }
];

export const MONEY_PERIODS = [
  { label: "This month", value: "thisMonth" },
  { label: "Last month", value: "lastMonth" },
  { label: "This year", value: "thisYear" },
  { label: "Custom range", value: "custom" }
];

/** Parses 'YYYY-MM-DD' as a local date (no timezone shift). */
export function parseDate(value) {
  if (!value) {
    return null;
  }
  const [y, m, d] = String(value).substring(0, 10).split("-").map(Number);
  return new Date(y, m - 1, d);
}

export function isoDate(date) {
  if (!date) {
    return null;
  }
  const pad = (n) => String(n).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** Returns { start, end } as ISO strings (either may be null = open-ended). */
export function periodRange(preset, todayIso, customStart, customEnd) {
  const today = parseDate(todayIso) || new Date();
  const y = today.getFullYear();
  const m = today.getMonth();
  switch (preset) {
    case "upcoming":
      return { start: isoDate(today), end: null };
    case "past":
      return { start: null, end: isoDate(new Date(y, m, today.getDate() - 1)) };
    case "thisMonth":
      return {
        start: isoDate(new Date(y, m, 1)),
        end: isoDate(new Date(y, m + 1, 0))
      };
    case "lastMonth":
      return {
        start: isoDate(new Date(y, m - 1, 1)),
        end: isoDate(new Date(y, m, 0))
      };
    case "thisYear":
      return {
        start: isoDate(new Date(y, 0, 1)),
        end: isoDate(new Date(y, 11, 31))
      };
    case "custom":
      return { start: customStart || null, end: customEnd || null };
    default:
      return { start: null, end: null };
  }
}

export function inRange(isoValue, range) {
  if (!isoValue) {
    return !range.start && !range.end;
  }
  const v = String(isoValue).substring(0, 10);
  return (!range.start || v >= range.start) && (!range.end || v <= range.end);
}

/** Totals for the money summary. Cancelled never counts; New / Contract Form Sent are flagged. */
export function moneyTotals(bookings) {
  const t = {
    count: 0,
    performanceFee: 0,
    travelFee: 0,
    expenses: 0,
    vocalEventsCommission: 0,
    recordCompanyCommission: 0,
    net: 0,
    unconfirmedCount: 0,
    unconfirmedNet: 0
  };
  bookings.forEach((b) => {
    if (EXCLUDED_FROM_TOTALS.includes(b.stage)) {
      return;
    }
    t.count += 1;
    t.performanceFee += b.performanceFee || 0;
    t.travelFee += b.travelFee || 0;
    t.expenses += b.expenses || 0;
    t.vocalEventsCommission += b.vocalEventsCommission || 0;
    t.recordCompanyCommission += b.recordCompanyCommission || 0;
    t.net += b.net || 0;
    if (NOT_YET_CONFIRMED.includes(b.stage)) {
      t.unconfirmedCount += 1;
      t.unconfirmedNet += b.net || 0;
    }
  });
  return t;
}

const moneyFormat = new Intl.NumberFormat("en-ZA", {
  style: "currency",
  currency: "ZAR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 2
});

export function formatMoney(value) {
  return moneyFormat.format(value || 0);
}

export function formatPercent(value) {
  const n = Number(value || 0);
  return `${Number.isInteger(n) ? n : n.toFixed(1)}%`;
}

export function formatDate(isoValue, withWeekday) {
  const d = parseDate(isoValue);
  if (!d) {
    return "";
  }
  return d.toLocaleDateString("en-ZA", {
    weekday: withWeekday ? "short" : undefined,
    day: "numeric",
    month: "short",
    year: "numeric"
  });
}

export function formatDateTime(value) {
  if (!value) {
    return "";
  }
  return new Date(value).toLocaleString("en-ZA", {
    weekday: "short",
    day: "numeric",
    month: "short",
    hour: "2-digit",
    minute: "2-digit"
  });
}

export function daysUntil(isoValue, todayIso) {
  const d = parseDate(isoValue);
  const t = parseDate(todayIso);
  if (!d || !t) {
    return null;
  }
  return Math.round((d - t) / 86400000);
}

export function countdownLabel(days) {
  if (days === null || days === undefined) {
    return "";
  }
  if (days === 0) {
    return "Today";
  }
  if (days === 1) {
    return "Tomorrow";
  }
  return `In ${days} days`;
}

export function stageClass(stage) {
  const key = (stage || "").toLowerCase().replace(/[^a-z]+/g, "-");
  return `stage stage-${key}`;
}

export function mapsUrl(explicitUrl, address, fallbackQuery) {
  if (explicitUrl) {
    return explicitUrl;
  }
  const q = address || fallbackQuery;
  return q
    ? `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(q)}`
    : null;
}

export function errorMessage(error) {
  if (!error) {
    return "Something went wrong.";
  }
  if (error.body && error.body.message) {
    return error.body.message;
  }
  if (Array.isArray(error.body)) {
    return error.body.map((e) => e.message).join(", ");
  }
  return error.message || "Something went wrong.";
}

export function isSessionError(error) {
  return /session has expired/i.test(errorMessage(error));
}

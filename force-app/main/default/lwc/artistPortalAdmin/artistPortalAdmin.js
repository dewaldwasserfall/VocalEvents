import { LightningElement, api } from "lwc";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import LightningConfirm from "lightning/confirm";
import getStatus from "@salesforce/apex/ArtistPortalAdminController.getStatus";
import sendInvite from "@salesforce/apex/ArtistPortalAdminController.sendInvite";
import unlock from "@salesforce/apex/ArtistPortalAdminController.unlock";
import revokeAll from "@salesforce/apex/ArtistPortalAdminController.revokeAll";
import createPreview from "@salesforce/apex/ArtistPortalAdminController.createPreview";

/** Artist record panel for managing Artist Portal access. */
export default class ArtistPortalAdmin extends LightningElement {
  @api recordId;
  status;
  busy = false;
  error;

  connectedCallback() {
    this.refresh();
  }

  async refresh() {
    try {
      this.status = await getStatus({ artistId: this.recordId });
      this.error = null;
    } catch (e) {
      this.error = this.message(e);
    }
  }

  get loaded() {
    return !!this.status;
  }

  get inviteLabel() {
    return this.status && this.status.passwordSet
      ? "Send password reset email"
      : "Send portal invite";
  }

  get statusLabel() {
    const s = this.status;
    if (!s) return "";
    if (!s.eligible) return "Not eligible: no Google Calendar Id";
    if (s.lockedUntil) return "Locked (too many failed logins)";
    if (!s.passwordSet) return "Not invited yet / no password";
    return "Active";
  }

  get statusClass() {
    const s = this.status;
    if (!s || !s.eligible) return "badge badge-off";
    if (s.lockedUntil) return "badge badge-warn";
    if (!s.passwordSet) return "badge badge-pending";
    return "badge badge-on";
  }

  get inviteDisabled() {
    return (
      this.busy ||
      !this.status ||
      !this.status.eligible ||
      !this.status.canManage ||
      !this.status.portalEnabled
    );
  }

  get unlockDisabled() {
    return (
      this.busy ||
      !this.status ||
      !this.status.lockedUntil ||
      !this.status.canManage
    );
  }

  get revokeDisabled() {
    return (
      this.busy ||
      !this.status ||
      !this.status.activeSessions ||
      !this.status.canManage
    );
  }

  get previewDisabled() {
    return (
      this.busy ||
      !this.status ||
      !this.status.eligible ||
      !this.status.canPreview ||
      !this.status.portalEnabled
    );
  }

  get showDisabledWarning() {
    return this.status && !this.status.portalEnabled;
  }

  async handleInvite() {
    const ok = await LightningConfirm.open({
      label: this.inviteLabel,
      message: `Email a set-password link to ${this.status.username}?`,
      theme: "default"
    });
    if (ok) {
      await this.run(
        () => sendInvite({ artistId: this.recordId }),
        `Email sent to ${this.status.username}.`
      );
    }
  }

  async handleUnlock() {
    await this.run(
      () => unlock({ artistId: this.recordId }),
      "Account unlocked."
    );
  }

  async handleRevoke() {
    const ok = await LightningConfirm.open({
      label: "Log out all devices",
      message:
        "End every active portal session and unused link for this artist?",
      theme: "warning"
    });
    if (ok) {
      await this.run(
        () => revokeAll({ artistId: this.recordId }),
        "All devices logged out."
      );
    }
  }

  async handlePreview() {
    this.busy = true;
    try {
      const url = await createPreview({ artistId: this.recordId });
      window.open(url, "_blank", "noopener");
      this.toast(
        "Preview opened in a new tab (valid for 30 minutes).",
        "success"
      );
    } catch (e) {
      this.toast(this.message(e), "error");
    } finally {
      this.busy = false;
    }
  }

  async run(fn, successMessage) {
    this.busy = true;
    try {
      await fn();
      this.toast(successMessage, "success");
      await this.refresh();
    } catch (e) {
      this.toast(this.message(e), "error");
    } finally {
      this.busy = false;
    }
  }

  toast(message, variant) {
    this.dispatchEvent(
      new ShowToastEvent({ title: "Artist Portal", message, variant })
    );
  }

  message(e) {
    return (
      (e && e.body && e.body.message) ||
      (e && e.message) ||
      "Something went wrong."
    );
  }
}

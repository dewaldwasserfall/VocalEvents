import { LightningElement } from "lwc";
import LOGO from "@salesforce/resourceUrl/VocalEventsLogo";
import login from "@salesforce/apex/ArtistPortalController.login";
import logout from "@salesforce/apex/ArtistPortalController.logout";
import requestPasswordReset from "@salesforce/apex/ArtistPortalController.requestPasswordReset";
import checkSetPasswordLink from "@salesforce/apex/ArtistPortalController.checkSetPasswordLink";
import completeSetPassword from "@salesforce/apex/ArtistPortalController.completeSetPassword";
import changePassword from "@salesforce/apex/ArtistPortalController.changePassword";
import getDashboard from "@salesforce/apex/ArtistPortalController.getDashboard";
import { errorMessage, isSessionError } from "c/artistPortalUtils";

const SESSION_KEY = "vePortalSession";
const PREVIEW_KEY = "vePortalPreview";
const MIN_PASSWORD = 10;
const FILE_REFRESH_DELAY_MS = 6000;

/**
 * Artist Portal container. Owns the session token and which screen is showing:
 * login | forgot | forgotSent | setPassword | dashboard | changePassword.
 * Everything the artist sees is read only; the only inputs are the login and password forms.
 */
export default class ArtistPortal extends LightningElement {
  logoUrl = LOGO;
  view = "loading";
  busy = false;
  error;
  notice;

  sessionToken;
  isPreview = false;
  dashboard;

  username = "";
  password = "";
  newPassword = "";
  confirmPassword = "";
  currentPassword = "";
  linkToken;
  linkInfo;

  connectedCallback() {
    const params = new URLSearchParams(window.location.search);
    const setpw = params.get("setpw");
    const preview = params.get("preview");
    if (setpw || preview) {
      this.clearUrlParams();
    }
    if (preview) {
      this.isPreview = true;
      this.sessionToken = preview;
      this.store(PREVIEW_KEY, sessionStorage, preview);
      this.loadDashboard();
    } else if (setpw) {
      this.openSetPassword(setpw);
    } else {
      const previewToken = this.read(PREVIEW_KEY, sessionStorage);
      const token = previewToken || this.read(SESSION_KEY, localStorage);
      this.isPreview = !!previewToken;
      if (token) {
        this.sessionToken = token;
        this.loadDashboard();
      } else {
        this.view = "login";
      }
    }
  }

  // ------------------------------------------------------------------ view flags
  get isLoading() {
    return this.view === "loading";
  }
  get isLogin() {
    return this.view === "login";
  }
  get isForgot() {
    return this.view === "forgot";
  }
  get isForgotSent() {
    return this.view === "forgotSent";
  }
  get isSetPassword() {
    return this.view === "setPassword";
  }
  get isDashboard() {
    return this.view === "dashboard";
  }
  get isChangePassword() {
    return this.view === "changePassword";
  }
  get showAuthCard() {
    return !this.isDashboard && !this.isLoading;
  }
  get setPasswordTitle() {
    return this.linkInfo && this.linkInfo.linkType === "Invite"
      ? "Welcome! Set your password"
      : "Choose a new password";
  }
  get passwordHint() {
    return `At least ${MIN_PASSWORD} characters.`;
  }

  // ------------------------------------------------------------------ inputs
  handleInput(event) {
    this[event.target.dataset.field] = event.target.value;
  }

  handleEnter(event) {
    if (event.key === "Enter") {
      const action = event.target.dataset.submit;
      if (action === "login") this.handleLogin();
      if (action === "forgot") this.handleForgot();
      if (action === "setPassword") this.handleSetPassword();
      if (action === "changePassword") this.handleChangePassword();
    }
  }

  // ------------------------------------------------------------------ login / logout
  async handleLogin() {
    if (!this.username || !this.password) {
      this.error = "Enter your username and password.";
      return;
    }
    await this.run(async () => {
      const result = await login({
        username: this.username,
        password: this.password,
        userAgent: this.userAgent
      });
      this.password = "";
      this.startSession(result.sessionToken, false);
      await this.loadDashboard();
    });
  }

  async handleLogout() {
    const token = this.sessionToken;
    this.endSession();
    this.view = "login";
    this.notice = "You have been logged out.";
    try {
      await logout({ sessionToken: token });
    } catch {
      // already logged out locally; nothing else to do
    }
  }

  // ------------------------------------------------------------------ forgot / set password
  showForgot() {
    this.reset();
    this.view = "forgot";
  }

  showLogin() {
    this.reset();
    this.view = "login";
  }

  async handleForgot() {
    if (!this.username) {
      this.error = "Enter your username (your Gmail address).";
      return;
    }
    await this.run(async () => {
      await requestPasswordReset({
        username: this.username,
        userAgent: this.userAgent
      });
      this.view = "forgotSent";
    });
  }

  async openSetPassword(token) {
    this.linkToken = token;
    this.view = "loading";
    try {
      this.linkInfo = await checkSetPasswordLink({ linkToken: token });
      this.view = "setPassword";
    } catch (e) {
      this.view = "login";
      this.error = errorMessage(e);
    }
  }

  async handleSetPassword() {
    if (!this.validateNew()) {
      return;
    }
    await this.run(async () => {
      const result = await completeSetPassword({
        linkToken: this.linkToken,
        newPassword: this.newPassword,
        userAgent: this.userAgent
      });
      this.newPassword = "";
      this.confirmPassword = "";
      this.linkToken = null;
      this.startSession(result.sessionToken, false);
      await this.loadDashboard();
    });
  }

  // ------------------------------------------------------------------ change password
  showChangePassword() {
    this.reset();
    this.view = "changePassword";
  }

  cancelChangePassword() {
    this.reset();
    this.view = "dashboard";
  }

  async handleChangePassword() {
    if (!this.currentPassword) {
      this.error = "Enter your current password.";
      return;
    }
    if (!this.validateNew()) {
      return;
    }
    await this.run(async () => {
      await changePassword({
        sessionToken: this.sessionToken,
        currentPassword: this.currentPassword,
        newPassword: this.newPassword
      });
      this.reset();
      this.view = "dashboard";
      this.notice = "Password changed. Any other devices have been logged out.";
    });
  }

  validateNew() {
    if (!this.newPassword || this.newPassword.length < MIN_PASSWORD) {
      this.error = `Your password must be at least ${MIN_PASSWORD} characters.`;
      return false;
    }
    if (this.newPassword !== this.confirmPassword) {
      this.error = "The two passwords do not match.";
      return false;
    }
    return true;
  }

  // ------------------------------------------------------------------ dashboard
  async loadDashboard() {
    this.view = this.dashboard ? this.view : "loading";
    try {
      const response = await getDashboard({
        sessionToken: this.sessionToken,
        refreshFiles: true
      });
      this.dashboard = response.data;
      this.isPreview = response.isPreview;
      this.view = "dashboard";
      this.scheduleFileRefresh();
    } catch (e) {
      const msg = errorMessage(e);
      this.endSession();
      this.view = "login";
      this.error = isSessionError(e)
        ? "Your session has expired. Please log in again."
        : msg;
    }
  }

  /**
   * Opening the dashboard asks Salesforce to refresh this artist's list of callsheet and statement
   * PDFs in the background; reload once shortly afterwards so newly generated files appear.
   */
  scheduleFileRefresh() {
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    setTimeout(async () => {
      if (
        !this.sessionToken ||
        (this.view !== "dashboard" && this.view !== "changePassword")
      ) {
        return;
      }
      try {
        const response = await getDashboard({
          sessionToken: this.sessionToken,
          refreshFiles: false
        });
        this.dashboard = response.data;
      } catch {
        // keep showing what we have; the next action will surface any session problem
      }
    }, FILE_REFRESH_DELAY_MS);
  }

  handleSessionExpired() {
    this.endSession();
    this.view = "login";
    this.error = "Your session has expired. Please log in again.";
  }

  dismissNotice() {
    this.notice = null;
  }

  // ------------------------------------------------------------------ helpers
  async run(fn) {
    this.busy = true;
    this.error = null;
    this.notice = null;
    try {
      await fn();
    } catch (e) {
      this.error = errorMessage(e);
    } finally {
      this.busy = false;
    }
  }

  reset() {
    this.error = null;
    this.notice = null;
    this.password = "";
    this.newPassword = "";
    this.confirmPassword = "";
    this.currentPassword = "";
  }

  startSession(token, preview) {
    this.sessionToken = token;
    this.isPreview = preview;
    this.store(SESSION_KEY, localStorage, token);
  }

  endSession() {
    this.sessionToken = null;
    this.dashboard = null;
    this.store(SESSION_KEY, localStorage, null);
    this.store(PREVIEW_KEY, sessionStorage, null);
  }

  get userAgent() {
    return (navigator.userAgent || "").substring(0, 255);
  }

  store(key, storage, value) {
    try {
      if (value) {
        storage.setItem(key, value);
      } else {
        storage.removeItem(key);
      }
    } catch {
      // storage blocked (private mode); session lasts for this page only
    }
  }

  read(key, storage) {
    try {
      return storage.getItem(key);
    } catch {
      return null;
    }
  }

  clearUrlParams() {
    try {
      const url = new URL(window.location.href);
      url.searchParams.delete("setpw");
      url.searchParams.delete("preview");
      window.history.replaceState(
        window.history.state,
        "",
        url.pathname + url.search + url.hash
      );
    } catch {
      // not critical
    }
  }
}

Ext.namespace("SYNO.SDS.eMMCfix");

// -----------------------------------------------------------------
// App entry point
// -----------------------------------------------------------------
Ext.define("SYNO.SDS._ThirdParty.App.eMMCfix", {
    extend: "SYNO.SDS.AppInstance",
    appWindowName: "SYNO.SDS.eMMCfix.MainWindow",
    constructor: function() {
        this.callParent(arguments);
    }
});

// -----------------------------------------------------------------
// Shared API helper
// -----------------------------------------------------------------
SYNO.SDS.eMMCfix.API_PATH = "/webman/3rdparty/eMMCfix/api.cgi";

// DEBUG: set to true to always show the "life exceeded" note, to check the
// layout and window height. Set back to false (or delete) when done.
SYNO.SDS.eMMCfix.DEBUG_SHOW_NOTE = true;

// serial is "" for the router, else a satellite's serial
SYNO.SDS.eMMCfix.apiCall = function(method, action, serial, callback) {
    var url = SYNO.SDS.eMMCfix.API_PATH + "?action=" + action + "&_ts=" + new Date().getTime();
    if (serial) { url += "&sat=" + encodeURIComponent(serial); }
    Ext.Ajax.request({
        url: url,
        method: method,
        // A satellite that is off or slow takes longer than the router
        timeout: 90000,
        success: function(response) {
            var resp;
            try {
                resp = Ext.decode(response.responseText);
            } catch (e) {
                resp = { success: false, message: "Bad response from api.cgi" };
            }
            callback(resp);
        },
        failure: function() {
            callback({ success: false, message: "Request to api.cgi failed" });
        }
    });
};

// -----------------------------------------------------------------
// Main window: eMMC life and syslog sampling patch state
// -----------------------------------------------------------------
Ext.define("SYNO.SDS.eMMCfix.MainWindow", {
    extend: "SYNO.SDS.AppWindow",

    constructor: function(a) {
        this.appInstance = a.appInstance;
        SYNO.SDS.eMMCfix.MainWindow.superclass.constructor.call(this, Ext.apply({
            layout: "fit",
            resizable: true,
            cls: "syno-app-win emmcfix-win",
            maximizable: true,
            minimizable: true,
            showHelp: false,
            width: 560,
            height: 390,
            minWidth: 560,
            minHeight: 390,
            html: this.buildHtml(),
            listeners: {
                afterrender: {
                    fn: this.onAfterRender,
                    scope: this
                }
            }
        }, a));
    },

    buildHtml: function() {
        return [
            '<style>',
            '  .emmcfix-body { display:flex; flex-direction:column; height:100%; padding:10px; box-sizing:border-box; font-size:13px; }',
            '  .emmcfix-head { flex:0 0 auto; display:flex; align-items:center; justify-content:space-between; margin:0 0 4px 0; }',
            '  .emmcfix-title { font-weight:bold; }',
            '  .emmcfix-unit { display:none; padding:2px 4px; font-size:13px; }',
            '  .emmcfix-out { flex:1 1 auto; margin:0 0 10px 0; overflow:auto; background:#161eb5; color:#ddd; padding:8px; font-family:Verdana,Arial,sans-serif; font-size:12px; white-space:pre-wrap; border-radius:4px; -webkit-user-select:text; -moz-user-select:text; user-select:text; }',
            '  .emmcfix-note { flex:0 0 auto; display:none; margin:0 0 10px 0; padding:6px 8px; font-size:12px; color:#555; background:#f4f4f4; border-left:3px solid #c60; border-radius:2px; }',
            '  .emmcfix-patch { flex:0 0 auto; display:flex; align-items:center; gap:8px; margin-bottom:6px; }',
            '  .emmcfix-state { font-weight:bold; }',
            '  .emmcfix-state.applied { color:#2e8b2e; }',
            '  .emmcfix-state.stock { color:#666; }',
            '  .emmcfix-state.unknown, .emmcfix-state.missing, .emmcfix-state.unreachable { color:#c00; }',
            '  .emmcfix-toolbar { flex:0 0 auto; display:flex; align-items:center; justify-content:flex-end; gap:8px; margin-bottom:6px; }',
            '  .emmcfix-toolbar button { padding:5px 18px; cursor:pointer; border-radius:4px; font-size:13px; font-weight:bold; border:1px solid #ccc; background-color:#fff; color:#555; }',
            '  .emmcfix-toolbar button:hover:not(:disabled) { border:1px solid #aaa; background-color:#f0f0f0; }',
            '  .emmcfix-toolbar button:disabled { opacity:0.5; cursor:default; }',
            '  .emmcfix-reboot { flex:0 0 auto; display:none; font-weight:bold; color:#c60; margin-bottom:4px; }',
            '  .emmcfix-modal-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .emmcfix-modal-backdrop.open { display:flex; }',
            '  .emmcfix-modal { position:relative; display:flex; flex-direction:column; background:#fff; color:#222; width:92%; height:85%; padding:14px; box-sizing:border-box; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); }',
            '  .emmcfix-modal-title { flex:0 0 auto; font-weight:bold; margin-bottom:8px; }',
            '  .emmcfix-log { flex:1 1 auto; margin:0 0 10px 0; overflow:auto; background:#161eb5; color:#ddd; padding:8px; font-family:Verdana,Arial,sans-serif; font-size:12px; white-space:pre-wrap; border-radius:4px; -webkit-user-select:text; -moz-user-select:text; user-select:text; }',
            '  .emmcfix-modal-buttons { flex:0 0 auto; text-align:right; }',
            '  .emmcfix-modal-buttons button { padding:5px 18px; cursor:pointer; border-radius:4px; font-size:13px; font-weight:bold; border:1px solid #ccc; background-color:#fff; color:#555; }',
            '  .emmcfix-modal-buttons button:hover { border:1px solid #aaa; background-color:#f0f0f0; }',
            '  .emmcfix-msg { flex:0 0 auto; min-height:16px; font-size:12px; color:#888; }',
            '</style>',
            '<div class="emmcfix-body">',
            '  <div class="emmcfix-head">',
            '    <span class="emmcfix-title">eMMC life</span>',
            '    <select class="emmcfix-unit"><option value="">Router</option></select>',
            '  </div>',
            '  <pre class="emmcfix-out">Loading&hellip;</pre>',
            '  <div class="emmcfix-note">Life time 11 means the chip has used more than its rated write cycles (the rating is conservative). Pre-EOL info is the value that signals imminent failure: 1 is normal, 2 is a warning, 3 is urgent. Back up your SRM configuration.</div>',
            '  <div class="emmcfix-patch">',
            '    <span>Syslog sampling patch:</span>',
            '    <span class="emmcfix-state">&hellip;</span>',
            '  </div>',
            '  <div class="emmcfix-toolbar">',
            '    <button type="button" class="emmcfix-patchbtn" disabled>Patch</button>',
            '    <button type="button" class="emmcfix-refresh">Refresh</button>',
            '    <button type="button" class="emmcfix-viewlog">View Log</button>',
            '  </div>',
            '  <div class="emmcfix-reboot">You need to reboot to apply the change</div>',
            '  <div class="emmcfix-msg"></div>',
            '  <div class="emmcfix-modal-backdrop">',
            '    <div class="emmcfix-modal">',
            '      <div class="emmcfix-modal-title">eMMC life log</div>',
            '      <pre class="emmcfix-log"></pre>',
            '      <div class="emmcfix-modal-buttons"><button type="button" class="emmcfix-close">Close</button></div>',
            '    </div>',
            '  </div>',
            '</div>'
        ].join("");
    },

    onAfterRender: function() {
        var el = this.body.dom;
        this.outEl = el.querySelector(".emmcfix-out");
        this.stateEl = el.querySelector(".emmcfix-state");
        this.refreshBtn = el.querySelector(".emmcfix-refresh");
        this.patchBtn = el.querySelector(".emmcfix-patchbtn");
        this.unitEl = el.querySelector(".emmcfix-unit");
        this.titleEl = el.querySelector(".emmcfix-modal-title");
        this.rebootEl = el.querySelector(".emmcfix-reboot");
        this.msgEl = el.querySelector(".emmcfix-msg");
        this.noteEl = el.querySelector(".emmcfix-note");
        this.backdropEl = el.querySelector(".emmcfix-modal-backdrop");
        this.logEl = el.querySelector(".emmcfix-log");

        Ext.fly(this.refreshBtn).on("click", this.refresh, this);
        Ext.fly(this.patchBtn).on("click", this.patch, this);
        Ext.fly(this.unitEl).on("change", this.refresh, this);
        Ext.fly(el.querySelector(".emmcfix-viewlog")).on("click", this.openLog, this);
        Ext.fly(el.querySelector(".emmcfix-close")).on("click", this.closeLog, this);
        // Click on the dimmed backdrop (but not the modal box itself) also closes it.
        Ext.fly(this.backdropEl).on("click", function(ev) {
            if (ev.getTarget() === this.backdropEl) { this.closeLog(); }
        }, this);

        // DSM's desktop chrome suppresses the native right-click menu
        // globally. Stopping propagation here lets Copy show up over our content.
        Ext.fly(el).on("contextmenu", function(ev) { ev.stopPropagation(); });

        this.loadUnits();
        this.refresh();
    },

    // The dropdown is only shown if the router has mesh satellites
    loadUnits: function() {
        SYNO.SDS.eMMCfix.apiCall("GET", "units", "", (function(resp) {
            var list = (resp && resp.success && resp.satellites) || [];
            Ext.each(list, function(sat) {
                this.unitEl.appendChild(new Option(sat.name, sat.serial));
            }, this);
            if (list.length) { this.unitEl.style.display = "inline-block"; }
        }).createDelegate(this));
    },

    setBusy: function(busy, msg) {
        this.msgEl.textContent = msg || "";
        this.refreshBtn.disabled = busy;
        this.unitEl.disabled = busy;
        // Patch is only offered while the selected unit is unpatched
        this.patchBtn.disabled = busy || this.patchState !== "stock";
    },

    showState: function(resp) {
        var labels = {
            applied: "Applied",
            stock: "Not applied",
            unknown: "Unknown (the job file is not the stock one)",
            missing: "Job file not found",
            unreachable: "Unknown (not reachable)"
        };
        var patch = resp.patch || "unknown";
        this.patchState = patch;
        this.stateEl.className = "emmcfix-state " + patch;
        this.stateEl.textContent = labels[patch] || patch;
        this.rebootEl.style.display = resp.reboot ? "block" : "none";
        if (resp.emmc !== undefined) {
            this.outEl.textContent = resp.emmc || "(no output)";
            this.noteEl.style.display = (SYNO.SDS.eMMCfix.DEBUG_SHOW_NOTE || /life exceeded/.test(resp.emmc || "")) ? "block" : "none";
        }
    },

    refresh: function() {
        this.patchState = "";
        this.stateEl.className = "emmcfix-state";
        this.stateEl.textContent = "\u2026";
        this.rebootEl.style.display = "none";
        this.noteEl.style.display = "none";
        this.outEl.textContent = "Loading\u2026";
        this.setBusy(true, "Reading\u2026");
        SYNO.SDS.eMMCfix.apiCall("GET", "status", this.unitEl.value, (function(resp) {
            if (resp && resp.success) {
                this.showState(resp);
            } else {
                this.outEl.textContent = (resp && resp.message) || "Failed to read the status";
            }
            this.setBusy(false, "");
        }).createDelegate(this));
    },

    patch: function() {
        this.setBusy(true, "Patching\u2026");
        SYNO.SDS.eMMCfix.apiCall("POST", "fix", this.unitEl.value, (function(resp) {
            if (resp && resp.patch) { this.showState(resp); }
            this.setBusy(false, (resp && resp.success) ? "" :
                (resp && resp.message) || "Patching failed");
        }).createDelegate(this));
    },

    openLog: function() {
        var unit = this.unitEl.options[this.unitEl.selectedIndex];
        this.titleEl.textContent = "eMMC life log - " + unit.text;
        this.logEl.textContent = "Loading\u2026";
        Ext.fly(this.backdropEl).addClass("open");
        SYNO.SDS.eMMCfix.apiCall("GET", "getlog", this.unitEl.value, (function(resp) {
            if (resp && resp.success) {
                this.logEl.textContent = resp.log || "(log is empty)";
                this.logEl.scrollTop = this.logEl.scrollHeight;
            } else {
                this.logEl.textContent = (resp && resp.message) || "Could not read the log";
            }
        }).createDelegate(this));
    },

    closeLog: function() {
        Ext.fly(this.backdropEl).removeClass("open");
    },

    onClose: function() {
        SYNO.SDS.eMMCfix.MainWindow.superclass.onClose.apply(this, arguments);
        return true;
    }
});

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

SYNO.SDS.eMMCfix.apiCall = function(action, callback) {
    Ext.Ajax.request({
        url: SYNO.SDS.eMMCfix.API_PATH + "?action=" + action + "&_ts=" + new Date().getTime(),
        method: "GET",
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
            height: 420,
            minWidth: 480,
            minHeight: 360,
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
            '  .emmcfix-title { flex:0 0 auto; font-weight:bold; margin:0 0 4px 0; }',
            '  .emmcfix-out { flex:1 1 auto; margin:0 0 10px 0; overflow:auto; background:#161eb5; color:#ddd; padding:8px; font-family:Verdana,Arial,sans-serif; font-size:12px; white-space:pre-wrap; border-radius:4px; -webkit-user-select:text; -moz-user-select:text; user-select:text; }',
            '  .emmcfix-patch { flex:0 0 auto; display:flex; align-items:center; gap:8px; margin-bottom:6px; }',
            '  .emmcfix-state { font-weight:bold; }',
            '  .emmcfix-state.applied { color:#2e8b2e; }',
            '  .emmcfix-state.stock { color:#666; }',
            '  .emmcfix-state.unknown, .emmcfix-state.missing { color:#c00; }',
            '  .emmcfix-toolbar { flex:0 0 auto; display:flex; align-items:center; gap:8px; margin-bottom:6px; }',
            '  .emmcfix-toolbar button { padding:5px 18px; cursor:pointer; border-radius:4px; font-size:13px; font-weight:bold; border:1px solid #ccc; background-color:#fff; color:#555; }',
            '  .emmcfix-toolbar button:hover:not(:disabled) { border:1px solid #aaa; background-color:#f0f0f0; }',
            '  .emmcfix-toolbar button:disabled { opacity:0.5; cursor:default; }',
            '  .emmcfix-reboot { flex:0 0 auto; display:none; font-weight:bold; color:#c60; margin-bottom:4px; }',
            '  .emmcfix-msg { flex:0 0 auto; min-height:16px; font-size:12px; color:#888; }',
            '</style>',
            '<div class="emmcfix-body">',
            '  <div class="emmcfix-title">eMMC life</div>',
            '  <pre class="emmcfix-out">Loading&hellip;</pre>',
            '  <div class="emmcfix-patch">',
            '    <span>Syslog sampling patch:</span>',
            '    <span class="emmcfix-state">&hellip;</span>',
            '  </div>',
            '  <div class="emmcfix-toolbar">',
            '    <button type="button" class="emmcfix-refresh">Refresh</button>',
            '  </div>',
            '  <div class="emmcfix-reboot">You need to reboot to apply the change</div>',
            '  <div class="emmcfix-msg"></div>',
            '</div>'
        ].join("");
    },

    onAfterRender: function() {
        var el = this.body.dom;
        this.outEl = el.querySelector(".emmcfix-out");
        this.stateEl = el.querySelector(".emmcfix-state");
        this.refreshBtn = el.querySelector(".emmcfix-refresh");
        this.rebootEl = el.querySelector(".emmcfix-reboot");
        this.msgEl = el.querySelector(".emmcfix-msg");

        Ext.fly(this.refreshBtn).on("click", this.refresh, this);

        // DSM's desktop chrome suppresses the native right-click menu
        // globally. Stopping propagation here lets Copy show up over our content.
        Ext.fly(el).on("contextmenu", function(ev) { ev.stopPropagation(); });

        this.refresh();
    },

    setBusy: function(busy, msg) {
        this.msgEl.textContent = msg || "";
        this.refreshBtn.disabled = busy;
    },

    showState: function(resp) {
        var labels = {
            applied: "Applied",
            stock: "Not applied",
            unknown: "Unknown (the job file is not the stock one)",
            missing: "Job file not found"
        };
        var patch = resp.patch || "unknown";
        this.stateEl.className = "emmcfix-state " + patch;
        this.stateEl.textContent = labels[patch] || patch;
        this.rebootEl.style.display = resp.reboot ? "block" : "none";
        if (resp.emmc !== undefined) {
            this.outEl.textContent = resp.emmc || "(no output)";
        }
    },

    refresh: function() {
        this.setBusy(true, "Reading…");
        SYNO.SDS.eMMCfix.apiCall("status", (function(resp) {
            if (resp && resp.success) {
                this.showState(resp);
                this.setBusy(false, "");
            } else {
                this.outEl.textContent = (resp && resp.message) || "Failed to read the status";
                this.setBusy(false, "");
            }
        }).createDelegate(this));
    },

    onClose: function() {
        SYNO.SDS.eMMCfix.MainWindow.superclass.onClose.apply(this, arguments);
        return true;
    }
});

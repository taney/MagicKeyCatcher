import Foundation

enum DisneyURLs {
    static let origin = "https://disneyland.disney.go.com"
    static let selectParty = URL(string: "https://disneyland.disney.go.com/entry-reservation/add/select-party")!
    static let publicCalendarBase = "https://disneyland.disney.go.com/passes/blockout-dates/api/get-availability/"
    static let availabilityV3 = "https://cme-dlr.wdprapps.disney.com/availability/api/v3/availabilities"
    static let availabilityV2 = "https://cme-dlr.wdprapps.disney.com/availability/api/v2/availabilities/"
    static let clientToken = "https://disneyland.disney.go.com/com-shared/api/get-token/"
}

enum DisneySessionScripts {
    static let bootstrap = """
    (function() {
      if (window.__mkcBootstrapped) { return; }
      window.__mkcBootstrapped = true;
      window.__mkcCaptured = window.__mkcCaptured || { passes: [], lastAvailability: null, lastParty: null };

      function rememberPasses(payload) {
        try {
          const found = [];
          const walk = (node) => {
            if (!node) return;
            if (Array.isArray(node)) { node.forEach(walk); return; }
            if (typeof node !== 'object') return;
            const visualId = node.visualId || node.visualID || node.entitlementId || node.passId;
            const sku = node.sku || node.productSku || node.productId || '';
            const name = node.guestName || node.name || node.displayName || node.passholderName || '';
            const passType = node.passType || node.productType || node.ticketType || node.skuName || '';
            if (visualId) {
              found.push({ visualId: String(visualId), sku: String(sku || ''), displayName: String(name || 'Magic Key Pass'), passType: String(passType || '') });
            }
            Object.keys(node).forEach((key) => walk(node[key]));
          };
          walk(payload);
          const existing = window.__mkcCaptured.passes || [];
          const map = {};
          existing.concat(found).forEach((item) => { if (item.visualId) map[item.visualId] = item; });
          window.__mkcCaptured.passes = Object.keys(map).map((key) => map[key]);
        } catch (e) {}
      }

      const originalFetch = window.fetch;
      window.fetch = async function() {
        const response = await originalFetch.apply(this, arguments);
        try {
          const url = String(arguments[0] && arguments[0].url ? arguments[0].url : arguments[0] || '');
          const clone = response.clone();
          const text = await clone.text();
          if (text && (text[0] === '{' || text[0] === '[')) {
            const json = JSON.parse(text);
            rememberPasses(json);
            if (url.indexOf('availabilit') !== -1) {
              window.__mkcCaptured.lastAvailability = json;
            }
            if (url.indexOf('party') !== -1 || url.indexOf('entitlement') !== -1 || url.indexOf('pass') !== -1) {
              window.__mkcCaptured.lastParty = json;
            }
          }
        } catch (e) {}
        return response;
      };
    })();
    """

    static let detectParty = """
    (function() {
      const passes = [];
      const seen = {};
      function add(visualId, sku, name, passType) {
        if (!visualId) return;
        const id = String(visualId);
        if (seen[id]) return;
        seen[id] = true;
        passes.push({
          visualId: id,
          sku: sku ? String(sku) : '',
          displayName: name ? String(name) : 'Magic Key Pass',
          passType: passType ? String(passType) : ''
        });
      }

      (window.__mkcCaptured && window.__mkcCaptured.passes || []).forEach((item) => {
        add(item.visualId, item.sku, item.displayName, item.passType);
      });

      const attrNodes = document.querySelectorAll('[data-visual-id], [data-visualid], [visualid], [data-entitlement-id]');
      attrNodes.forEach((node) => {
        add(
          node.getAttribute('data-visual-id') || node.getAttribute('data-visualid') || node.getAttribute('visualid') || node.getAttribute('data-entitlement-id'),
          node.getAttribute('data-sku') || node.getAttribute('sku') || '',
          (node.getAttribute('aria-label') || node.textContent || '').trim().slice(0, 80),
          node.getAttribute('data-pass-type') || ''
        );
      });

      document.querySelectorAll('input[type="checkbox"]').forEach((input) => {
        const root = input.closest('label, li, article, section, div') || input.parentElement;
        const text = ((root && root.innerText) || input.getAttribute('aria-label') || '').replace(/\\s+/g, ' ').trim();
        const visual = input.getAttribute('data-visual-id') || input.value || '';
        const looksLikeId = /^[A-Za-z0-9_-]{6,}$/.test(visual);
        if (looksLikeId || /magic key|pass|inspire|believe|enchant|imagine/i.test(text)) {
          add(looksLikeId ? visual : (input.id || text), input.getAttribute('data-sku') || '', text.slice(0, 80), '');
        }
      });

      const bodyText = (document.body && document.body.innerText) || '';
      const hasPassword = !!document.querySelector('input[type="password"]');
      const hasOneId = !!document.querySelector('iframe[id*="oneid"], iframe[src*="registerdisney"], iframe[src*="cdn.registerdisney"]');
      const signedInHint = /sign out|log out|my magic key|select party|party members/i.test(bodyText) || passes.length > 0;
      const loginRequired = hasPassword || hasOneId || (/sign in|log in/i.test(bodyText) && !signedInHint);
      return JSON.stringify({
        signedIn: !loginRequired && signedInHint,
        loginRequired: loginRequired,
        passes: passes,
        pageURL: location.href
      });
    })();
    """

    static func fetchAvailability(payloadJSON: String, v2Query: String) -> String {
        """
        (async function() {
          const payload = \(payloadJSON);
          async function postV3() {
            const response = await fetch('\(DisneyURLs.availabilityV3)', {
              method: 'POST',
              credentials: 'include',
              headers: { 'Accept': 'application/json', 'Content-Type': 'application/json' },
              body: JSON.stringify(payload)
            });
            const body = await response.text();
            return { status: response.status, body: body, endpoint: 'v3' };
          }
          async function getV2() {
            const response = await fetch('\(DisneyURLs.availabilityV2)?\(v2Query)', {
              method: 'GET',
              credentials: 'include',
              headers: { 'Accept': 'application/json' }
            });
            const body = await response.text();
            return { status: response.status, body: body, endpoint: 'v2' };
          }
          try {
            const v3 = await postV3();
            if (v3.status >= 200 && v3.status < 300 && v3.body && v3.body[0] !== '<') {
              return JSON.stringify(v3);
            }
            const v2 = await getV2();
            return JSON.stringify(v2.status >= 200 && v2.status < 300 ? v2 : v3);
          } catch (error) {
            try {
              const v2 = await getV2();
              return JSON.stringify(v2);
            } catch (fallbackError) {
              return JSON.stringify({ status: 0, body: String(error), endpoint: 'error' });
            }
          }
        })();
        """
    }

    static func quickBook(visualIdsJSON: String, date: String) -> String {
        """
        (async function() {
          const selected = \(visualIdsJSON);
          const targetDate = '\(date)';
          const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

          function clickIfNeeded(checkbox, shouldCheck) {
            if (!checkbox) return;
            const checked = checkbox.checked || checkbox.getAttribute('aria-checked') === 'true';
            if (checked !== shouldCheck) { checkbox.click(); }
          }

          for (let attempt = 0; attempt < 20; attempt++) {
            const boxes = Array.from(document.querySelectorAll('input[type="checkbox"]'));
            if (boxes.length) {
              boxes.forEach((box) => {
                const root = box.closest('label, li, article, section, div') || box.parentElement;
                const text = ((root && root.innerText) || '') + ' ' + (box.value || '') + ' ' + (box.getAttribute('data-visual-id') || '');
                const match = selected.some((id) => text.indexOf(id) !== -1);
                const looksLikePass = /magic key|pass|inspire|believe|enchant|imagine|guest/i.test(text) || selected.length === boxes.length;
                if (selected.length === 0 || match || looksLikePass) {
                  clickIfNeeded(box, selected.length === 0 || match || looksLikePass);
                }
              });
              break;
            }
            await sleep(300);
          }

          const next = Array.from(document.querySelectorAll('button, a, [role="button"]')).find((el) => /^(next|continue)$/i.test((el.innerText || '').trim()));
          if (next) { next.click(); }

          for (let attempt = 0; attempt < 25; attempt++) {
            const day = document.querySelector('com-calendar-date[slot="' + targetDate + '"]');
            if (day) {
              day.click();
              return JSON.stringify({ ok: true, date: targetDate });
            }
            const nextMonth = document.querySelector('com-calendar-button#nextArrow, #nextArrow');
            if (nextMonth && attempt > 4) { nextMonth.click(); }
            await sleep(350);
          }
          return JSON.stringify({ ok: false, date: targetDate });
        })();
        """
    }
}

import Foundation

enum DisneyURLs {
    static let origin = "https://disneyland.disney.go.com"
    static let selectParty = URL(string: "https://disneyland.disney.go.com/entry-reservation/add/select-party")!
    static let publicCalendarBase = "https://disneyland.disney.go.com/passes/blockout-dates/api/get-availability/"
    static let availabilityV3 = "https://cme-dlr.wdprapps.disney.com/availability/api/v3/availabilities"
    static let availabilityV2 = "https://cme-dlr.wdprapps.disney.com/availability/api/v2/availabilities/"
    static let clientToken = "https://disneyland.disney.go.com/profile-api/authentication/get-client-token/"
}

enum DisneySessionScripts {
    static let bootstrap = """
    (function() {
      if (window.__mkcBootstrapped) { return; }
      window.__mkcBootstrapped = true;
      window.__mkcCaptured = window.__mkcCaptured || { passes: [], lastAvailability: null, lastParty: null, signedIn: false };

      function postCapture() {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mkcCapture) {
            window.webkit.messageHandlers.mkcCapture.postMessage(JSON.stringify(window.__mkcCaptured));
          }
        } catch (e) {}
      }

      function rememberPasses(payload) {
        try {
          const found = [];
          const walk = (node) => {
            if (!node) return;
            if (Array.isArray(node)) { node.forEach(walk); return; }
            if (typeof node !== 'object') return;
            const visualId = node.visualId || node.visualID || node.entitlementId || node.passId || node.ticketVisualId;
            const sku = node.sku || node.productSku || node.productId || '';
            const name = node.guestName || node.passholderName || node.displayName || [node.firstName || node.guestFirstName, node.lastName || node.guestLastName].filter(Boolean).join(' ') || node.name || '';
            const passType = node.passType || node.productType || node.ticketType || node.skuName || node.productName || '';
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
          if (found.length) { postCapture(); }
        } catch (e) {}
      }

      function inspectBody(url, text) {
        try {
          if (!text) return;
          const trimmed = String(text).trim();
          if (trimmed[0] !== '{' && trimmed[0] !== '[') return;
          const json = JSON.parse(trimmed);
          rememberPasses(json);
          const lower = String(url || '').toLowerCase();
          if (lower.indexOf('availabilit') !== -1) {
            window.__mkcCaptured.lastAvailability = json;
          }
          if (lower.indexOf('party') !== -1 || lower.indexOf('guest') !== -1 || lower.indexOf('entitlement') !== -1 || lower.indexOf('pass') !== -1 || lower.indexOf('reservation') !== -1) {
            window.__mkcCaptured.lastParty = json;
          }
        } catch (e) {}
      }

      const originalFetch = window.fetch;
      window.fetch = async function() {
        const response = await originalFetch.apply(this, arguments);
        try {
          const url = String(arguments[0] && arguments[0].url ? arguments[0].url : arguments[0] || '');
          const clone = response.clone();
          inspectBody(url, await clone.text());
        } catch (e) {}
        return response;
      };

      const originalOpen = XMLHttpRequest.prototype.open;
      const originalSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(method, url) {
        this.__mkcUrl = url;
        return originalOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function() {
        this.addEventListener('load', function() {
          inspectBody(this.__mkcUrl || '', this.responseText || '');
        });
        return originalSend.apply(this, arguments);
      };

      const observer = new MutationObserver(function() { postCapture(); });
      const startObserving = function() {
        if (document.documentElement) {
          observer.observe(document.documentElement, { childList: true, subtree: true });
        }
      };
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', startObserving);
      } else {
        startObserving();
      }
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
          displayName: name ? String(name).replace(/\\s+/g, ' ').trim().slice(0, 80) : 'Magic Key Pass',
          passType: passType ? String(passType) : ''
        });
      }

      function walk(root, visit) {
        visit(root);
        const nodes = root.querySelectorAll ? root.querySelectorAll('*') : [];
        nodes.forEach((node) => {
          if (node.shadowRoot) { walk(node.shadowRoot, visit); }
        });
      }

      (window.__mkcCaptured && window.__mkcCaptured.passes || []).forEach((item) => {
        add(item.visualId, item.sku, item.displayName, item.passType);
      });

      walk(document, (root) => {
        if (!root.querySelectorAll) return;
        root.querySelectorAll('[data-visual-id], [data-visualid], [visualid], [data-entitlement-id], com-checkbox, [role="checkbox"]').forEach((node) => {
          const visual = node.getAttribute('data-visual-id') || node.getAttribute('data-visualid') || node.getAttribute('visualid') || node.getAttribute('data-entitlement-id') || '';
          const text = (node.getAttribute('aria-label') || node.innerText || node.textContent || '').replace(/\\s+/g, ' ').trim();
          if (visual) {
            add(visual, node.getAttribute('data-sku') || node.getAttribute('sku') || '', text, node.getAttribute('data-pass-type') || '');
          }
        });
        root.querySelectorAll('input[type="checkbox"]').forEach((input) => {
          const host = input.getRootNode && input.getRootNode().host;
          const rootNode = input.closest('label, li, article, section, div, com-checkbox') || host || input.parentElement;
          const text = ((rootNode && (rootNode.innerText || rootNode.textContent)) || input.getAttribute('aria-label') || '').replace(/\\s+/g, ' ').trim();
          const visual = input.getAttribute('data-visual-id') || (host && (host.getAttribute('data-visual-id') || host.getAttribute('visualid'))) || '';
          if (visual) {
            add(visual, input.getAttribute('data-sku') || '', text, '');
          }
        });
      });

      if (!passes.length) {
        const bodyText = (document.body && document.body.innerText) || '';
        if (/create your party/i.test(bodyText)) {
          const lines = bodyText.split(/\\n+/).map((line) => line.trim()).filter(Boolean);
          lines.forEach((line, index) => {
            const next = lines[index + 1] || '';
            const looksLikeName = /^[A-Z][A-Za-z'.-]+(?: [A-Z][A-Za-z'.-]+)+$/.test(line);
            const looksLikePass = /magic key|inspire|believe|enchant|imagine|pass/i.test(next);
            if (looksLikeName && looksLikePass) {
              add('party-' + (index + 1) + '-' + line.toLowerCase().replace(/\\s+/g, '-'), '', line, next);
            }
          });
        }
      }

      const cookie = document.cookie || '';
      const cookieSignedIn = /(?:^|; )(?:pep_oauth_token|pep_oauth_refresh_token|AUTH_TOKEN|access_token)=/.test(cookie);
      const bodyText = (document.body && document.body.innerText) || '';
      const hasPassword = !!document.querySelector('input[type="password"]');
      const hasOneId = !!document.querySelector('iframe[id*="oneid"], iframe[src*="registerdisney"], iframe[src*="cdn.registerdisney"]');
      const partyVisible = /create your party|select party|party members/i.test(bodyText) || passes.length > 0;
      const signedIn = cookieSignedIn || partyVisible || !!(window.__mkcCaptured && window.__mkcCaptured.signedIn);
      const loginRequired = !signedIn && (hasPassword || hasOneId || /sign in|log in/i.test(bodyText));
      return JSON.stringify({
        signedIn: signedIn,
        loginRequired: loginRequired,
        passes: passes,
        pageURL: location.href
      });
    })();
    """

    static let probePartyAPIs = """
    (async function() {
      const endpoints = [
        '/entry-reservation/api/guests',
        '/entry-reservation/api/party',
        '/entry-reservation/api/eligible-guests',
        '/admission/api/lexicon-view-assembler-service/dlr/tickets/product-instances/relationships/'
      ];
      const collected = [];
      for (const endpoint of endpoints) {
        try {
          const response = await fetch(endpoint, { credentials: 'include', headers: { 'Accept': 'application/json' } });
          const text = await response.text();
          if (text && (text.trim()[0] === '{' || text.trim()[0] === '[')) {
            collected.push(text);
          }
        } catch (e) {}
      }
      return JSON.stringify(collected);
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

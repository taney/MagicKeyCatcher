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
      window.__mkcCaptured = window.__mkcCaptured || { passes: [], fetchHits: 0, shadowRoots: 0, lastURL: '' };
      window.__mkcClosedRoots = window.__mkcClosedRoots || [];

      try {
        const originalAttachShadow = Element.prototype.attachShadow;
        Element.prototype.attachShadow = function(init) {
          const root = originalAttachShadow.call(this, init);
          try {
            window.__mkcClosedRoots.push(root);
            window.__mkcCaptured.shadowRoots = window.__mkcClosedRoots.length;
          } catch (e) {}
          return root;
        };
      } catch (e) {}

      function postCapture() {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mkcCapture) {
            window.webkit.messageHandlers.mkcCapture.postMessage(JSON.stringify({
              passes: window.__mkcCaptured.passes || [],
              pageText: collectText(),
              pageURL: location.href,
              fetchHits: window.__mkcCaptured.fetchHits || 0,
              shadowRoots: (window.__mkcClosedRoots || []).length,
              frame: true
            }));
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
            const visualId = node.visualId || node.visualID || node.entitlementId || node.passId || node.ticketVisualId || node.barcode || node.ticketNumber || node.passNumber;
            const sku = node.sku || node.productSku || node.productId || '';
            const name = node.guestName || node.passholderName || node.displayName || [node.firstName || node.guestFirstName, node.lastName || node.guestLastName].filter(Boolean).join(' ') || '';
            const passType = node.passType || node.productType || node.ticketType || node.skuName || node.productName || node.passName || '';
            if (visualId && (name || passType || node.visualId || node.entitlementId || node.barcode)) {
              found.push({ visualId: String(visualId), sku: String(sku || ''), displayName: String(name || 'Magic Key Pass'), passType: String(passType || '') });
            }
            Object.keys(node).forEach((key) => walk(node[key]));
          };
          walk(payload);
          const existing = window.__mkcCaptured.passes || [];
          const map = {};
          existing.concat(found).forEach((item) => { if (item.visualId) map[item.visualId] = item; });
          window.__mkcCaptured.passes = Object.keys(map).map((key) => map[key]);
          if (found.length) {
            window.__mkcCaptured.fetchHits = (window.__mkcCaptured.fetchHits || 0) + found.length;
            postCapture();
          }
        } catch (e) {}
      }

      function inspectBody(url, text) {
        try {
          if (!text) return;
          const trimmed = String(text).trim();
          if (trimmed[0] !== '{' && trimmed[0] !== '[') return;
          rememberPasses(JSON.parse(trimmed));
          window.__mkcCaptured.lastURL = String(url || '');
        } catch (e) {}
      }

      function requestURL(input) {
        try {
          if (!input) return '';
          if (typeof input === 'string') return input;
          if (input.url) return String(input.url);
          return String(input);
        } catch (e) { return ''; }
      }

      function collectText() {
        const chunks = [];
        const visit = (root) => {
          if (!root) return;
          try {
            const text = root.innerText || root.textContent || '';
            if (text) chunks.push(text);
          } catch (e) {}
          const nodes = root.querySelectorAll ? root.querySelectorAll('*') : [];
          nodes.forEach((node) => {
            if (node.shadowRoot) visit(node.shadowRoot);
          });
        };
        visit(document);
        (window.__mkcClosedRoots || []).forEach(visit);
        try {
          for (let i = 0; i < window.frames.length; i++) {
            try { chunks.push(window.frames[i].document.body ? window.frames[i].document.body.innerText : ''); } catch (e) {}
          }
        } catch (e) {}
        try {
          for (let i = 0; i < sessionStorage.length; i++) {
            const value = sessionStorage.getItem(sessionStorage.key(i));
            if (value && (value[0] === '{' || value[0] === '[')) inspectBody('sessionStorage', value);
          }
          for (let i = 0; i < localStorage.length; i++) {
            const value = localStorage.getItem(localStorage.key(i));
            if (value && (value[0] === '{' || value[0] === '[')) inspectBody('localStorage', value);
          }
        } catch (e) {}
        return chunks.join('\\n');
      }

      const originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = async function() {
          const response = await originalFetch.apply(this, arguments);
          try {
            const url = requestURL(arguments[0]);
            const clone = response.clone();
            inspectBody(url, await clone.text());
          } catch (e) {}
          return response;
        };
      }

      const originalOpen = XMLHttpRequest.prototype.open;
      const originalSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(method, url) {
        this.__mkcUrl = url;
        return originalOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function() {
        this.addEventListener('load', function() {
          try { inspectBody(this.__mkcUrl || '', this.responseText || ''); } catch (e) {}
        });
        return originalSend.apply(this, arguments);
      };

      // Do not poll the DOM on a timer. A 1.5s scan loop republished unchanged
      // passes and forced the app to rewrite state on every tick.
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', function() { collectText(); });
      }
    })();
    """

    static let detectParty = """
    (function() {
      const passes = [];
      const seen = {};
      let framesScanned = 1;
      let shadowRoots = 0;
      const texts = [];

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

      function visit(root) {
        if (!root) return;
        try {
          const text = root.innerText || root.textContent || '';
          if (text) texts.push(text);
        } catch (e) {}
        const nodes = root.querySelectorAll ? root.querySelectorAll('*') : [];
        nodes.forEach((node) => {
          if (node.shadowRoot) {
            shadowRoots += 1;
            visit(node.shadowRoot);
          }
        });
      }

      function scanWindow(win) {
        try {
          visit(win.document);
          ((win.__mkcClosedRoots) || []).forEach((root) => { shadowRoots += 1; visit(root); });
          ((win.__mkcCaptured && win.__mkcCaptured.passes) || []).forEach((item) => {
            add(item.visualId, item.sku, item.displayName, item.passType);
          });
          for (let i = 0; i < win.frames.length; i++) {
            framesScanned += 1;
            try { scanWindow(win.frames[i]); } catch (e) {}
          }
        } catch (e) {}
      }

      scanWindow(window);
      const pageText = texts.join('\\n');
      const ignoredLine = /^(create your party|magic key pass|select party|party members|age\\b.*|.*reservations available.*)$/i;
      const nameLine = /^[A-Z][A-Za-z'.-]+(?: [A-Z][A-Za-z'.-]+)+$/;
      const passLine = /((?:Imagine|Enchant|Believe|Inspire|Dream|Magic) Key(?: Pass)?)\\s*\\((\\d{4,})\\)/i;
      const lines = pageText.split(/\\n+/).map((line) => line.trim()).filter((line) => line && !ignoredLine.test(line));
      lines.forEach((line, index) => {
        if (!nameLine.test(line) || /key pass|reservations available|create your party/i.test(line)) return;
        const window = lines.slice(index, index + 4).join('\\n');
        const pass = window.match(passLine);
        if (pass) { add('pass-' + pass[2], '', line, pass[1]); }
      });

      const bodyText = pageText || ((document.body && document.body.innerText) || '');
      const hasPassword = !!document.querySelector('input[type="password"]');
      const hasOneId = !!document.querySelector('iframe[id*="oneid"], iframe[src*="registerdisney"], iframe[src*="cdn.registerdisney"]');
      const loginPage = hasPassword || hasOneId || /\\/login|signin|sign-in/i.test(location.href);
      const partyVisible = /create your party|magic key pass|imagine key|inspire key|believe key|enchant key/i.test(bodyText) || passes.length > 0;
      const signedIn = !loginPage && (partyVisible || passes.length > 0);
      return JSON.stringify({
        signedIn: signedIn,
        loginRequired: loginPage,
        loginPage: loginPage,
        passes: passes,
        pageURL: location.href,
        pageText: pageText.slice(0, 20000),
        framesScanned: framesScanned,
        shadowRoots: shadowRoots,
        fetchHits: (window.__mkcCaptured && window.__mkcCaptured.fetchHits) || 0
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
      let lastStatus = 0;
      const fetchWithTimeout = async (endpoint) => {
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 8000);
        try {
          return await fetch(endpoint, { credentials: 'include', headers: { 'Accept': 'application/json' }, signal: controller.signal });
        } finally {
          clearTimeout(timer);
        }
      };
      for (const endpoint of endpoints) {
        try {
          const response = await fetchWithTimeout(endpoint);
          lastStatus = response.status;
          const text = await response.text();
          if (text && (text.trim()[0] === '{' || text.trim()[0] === '[')) {
            collected.push(text);
          }
        } catch (e) {}
      }
      return JSON.stringify({ bodies: collected, status: lastStatus });
    })();
    """

    static func fetchAvailability(payloadJSON: String, v2Query: String) -> String {
        """
        (async function() {
          const payload = \(payloadJSON);
          const fetchWithTimeout = async (url, options) => {
            const controller = new AbortController();
            const timer = setTimeout(() => controller.abort(), 15000);
            try {
              return await fetch(url, Object.assign({}, options, { signal: controller.signal }));
            } finally {
              clearTimeout(timer);
            }
          };
          async function readClientToken() {
            try {
              // get-client-token answers POST with HTTP 405; GET returns the token.
              const response = await fetchWithTimeout('\(DisneyURLs.clientToken)', {
                method: 'GET',
                credentials: 'include',
                headers: { 'Accept': 'application/json' }
              });
              const text = await response.text();
              try {
                const json = JSON.parse(text);
                if (json && json.access_token) return String(json.access_token);
              } catch (e) {}
            } catch (e) {}
            return '';
          }
          const token = await readClientToken();
          function headers(extra) {
            const value = Object.assign({ 'Accept': 'application/json' }, extra || {});
            if (token) { value['Authorization'] = 'Bearer ' + token; }
            return value;
          }
          async function postV3() {
            const response = await fetchWithTimeout('\(DisneyURLs.availabilityV3)', {
              method: 'POST',
              credentials: 'include',
              headers: headers({ 'Content-Type': 'application/json' }),
              body: JSON.stringify(payload)
            });
            const body = await response.text();
            return { status: response.status, body: body, endpoint: 'v3', authorized: !!token, tokenSource: token ? 'client-token' : 'none' };
          }
          async function getV2() {
            const response = await fetchWithTimeout('\(DisneyURLs.availabilityV2)?\(v2Query)', {
              method: 'GET',
              credentials: 'include',
              headers: headers()
            });
            const body = await response.text();
            return { status: response.status, body: body, endpoint: 'v2', authorized: !!token, tokenSource: token ? 'client-token' : 'none' };
          }
          try {
            const v3 = await postV3();
            if (v3.status >= 200 && v3.status < 300 && v3.body && v3.body[0] !== '<') {
              return JSON.stringify(v3);
            }
            const v2 = await getV2();
            if (v2.status >= 200 && v2.status < 300) {
              return JSON.stringify(v2);
            }
            return JSON.stringify((v2.status === 401 || v2.status === 403) ? v2 : v3);
          } catch (error) {
            try {
              const v2 = await getV2();
              return JSON.stringify(v2);
            } catch (fallbackError) {
              return JSON.stringify({ status: 0, body: String(error), endpoint: 'error', authorized: !!token, tokenSource: token ? 'client-token' : 'none' });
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
          const fail = (stage, message) => JSON.stringify({ ok: false, stage: stage, date: targetDate, message: message });
          function digits(value) { return String(value || '').replace(/\\D/g, ''); }
          function matchesPass(text, id) {
            if (!id) return false;
            if (text.indexOf(id) !== -1) return true;
            const idDigits = digits(id);
            const tail = idDigits.length >= 4 ? idDigits.slice(-4) : '';
            return !!tail && text.indexOf(tail) !== -1;
          }
          function roots() {
            const found = [document];
            const walk = (root) => {
              const nodes = root.querySelectorAll ? root.querySelectorAll('*') : [];
              nodes.forEach((node) => {
                if (node.shadowRoot) {
                  found.push(node.shadowRoot);
                  walk(node.shadowRoot);
                }
              });
            };
            walk(document);
            (window.__mkcClosedRoots || []).forEach((root) => { found.push(root); walk(root); });
            return found;
          }
          function partyBoxes() {
            const boxes = [];
            roots().forEach((root) => {
              root.querySelectorAll('input[type="checkbox"], [role="checkbox"], com-checkbox').forEach((box) => boxes.push(box));
            });
            return boxes;
          }
          function checked(box) {
            return !!(box.checked || box.getAttribute('aria-checked') === 'true');
          }
          function rowText(box) {
            const root = box.closest('label, li, article, section, div') || box.parentElement;
            return ((root && root.innerText) || '') + ' ' + (box.value || '') + ' ' + (box.getAttribute('data-visual-id') || '');
          }
          function calendarDay() {
            for (const root of roots()) {
              const day = root.querySelector('com-calendar-date[slot="' + targetDate + '"]');
              if (day) return day;
            }
            return null;
          }
          async function jumpToDate() {
            for (let attempt = 0; attempt < 16; attempt++) {
              const day = calendarDay();
              if (day) {
                day.click();
                return JSON.stringify({ ok: true, date: targetDate });
              }
              const nextMonth = document.querySelector('com-calendar-button#nextArrow, #nextArrow');
              if (nextMonth && attempt > 2 && attempt < 8) { nextMonth.click(); }
              await sleep(350);
            }
            return fail('calendar', 'Passes are selected, but the date calendar did not open. Choose the date on this page.');
          }

          if (calendarDay()) { return await jumpToDate(); }

          let boxes = [];
          for (let attempt = 0; attempt < 40; attempt++) {
            boxes = partyBoxes();
            const text = (document.body && document.body.innerText) || '';
            if (boxes.length && /create your party|magic key pass/i.test(text)) { break; }
            if (calendarDay()) { return await jumpToDate(); }
            await sleep(400);
          }
          boxes = partyBoxes();
          if (!boxes.length) {
            return fail('party', 'The party page did not finish loading. Select the passes here, then continue.');
          }

          let matched = 0;
          boxes.forEach((box) => {
            const match = selected.some((id) => matchesPass(rowText(box), id));
            if (!match) { return; }
            matched += 1;
            if (!checked(box)) { box.click(); }
          });
          if (selected.length && matched === 0) {
            return fail('select', 'Could not match the selected passes on this page. Tick them yourself, then continue.');
          }
          await sleep(450);
          const stillSelected = partyBoxes().filter((box) => selected.some((id) => matchesPass(rowText(box), id)) && checked(box)).length;
          if (selected.length && stillSelected === 0) {
            return fail('select', 'The selected passes did not stay checked. Tick them yourself, then continue.');
          }

          let next = null;
          roots().some((root) => {
            next = Array.from(root.querySelectorAll('button, a, [role="button"], com-button')).find((el) => {
              const label = (el.innerText || el.textContent || '').trim();
              const disabled = el.disabled || el.getAttribute('aria-disabled') === 'true';
              return !disabled && /^(next|continue)$/i.test(label);
            });
            return !!next;
          });
          if (!next) {
            return fail('party', 'Passes are selected. Tap Next on the Disney page to choose the date.');
          }
          next.click();
          return await jumpToDate();
        })();
        """
    }
}

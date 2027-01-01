import Foundation

enum DisneyURLs {
    static let origin = "https://disneyland.disney.go.com"
    static let selectParty = URL(string: "https://disneyland.disney.go.com/entry-reservation/add/select-party")!
    static let login = URL(string: "https://disneyland.disney.go.com/login/")!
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
            if (window.__mkcClosedRoots.length < 40) {
              window.__mkcClosedRoots.push(root);
            }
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
        let visited = 0;
        const visit = (root, depth) => {
          if (!root || depth > 6 || visited > 400) return;
          try {
            const text = (root.innerText || root.textContent || '').slice(0, 4000);
            if (text) chunks.push(text);
          } catch (e) {}
          const children = root.children ? Array.from(root.children) : [];
          for (let i = 0; i < children.length && visited < 400; i++) {
            visited += 1;
            const node = children[i];
            if (node && node.shadowRoot) visit(node.shadowRoot, depth + 1);
            else if (node && node.children && node.children.length) visit(node, depth);
          }
        };
        visit(document, 0);
        (window.__mkcClosedRoots || []).slice(0, 20).forEach((root) => visit(root, 1));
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
            if (/pass|party|guest|entitlement|visual/i.test(url)) {
              const clone = response.clone();
              const text = await clone.text();
              if (text && text.length < 200000) inspectBody(url, text);
            }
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
          try {
            const url = String(this.__mkcUrl || '');
            const text = this.responseText || '';
            if (/pass|party|guest|entitlement|visual/i.test(url) && text.length < 200000) inspectBody(url, text);
          } catch (e) {}
        });
        return originalSend.apply(this, arguments);
      };

      // Do not walk the party page on load. The reservation SPA builds a large
      // shadow tree, and a full walk right after Create Your Party renders was
      // killing the WebContent process. Pass capture runs later, with a bound.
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

      let visited = 0;
      function visit(root, depth) {
        if (!root || depth > 6 || visited > 400) return;
        try {
          const text = (root.innerText || root.textContent || '').slice(0, 4000);
          if (text) texts.push(text);
        } catch (e) {}
        const children = root.children ? Array.from(root.children) : [];
        for (let i = 0; i < children.length && visited < 400; i++) {
          visited += 1;
          const node = children[i];
          if (node && node.shadowRoot) {
            shadowRoots += 1;
            visit(node.shadowRoot, depth + 1);
          } else if (node && node.children && node.children.length) {
            visit(node, depth);
          }
        }
      }

      function scanWindow(win) {
        try {
          visit(win.document, 0);
          ((win.__mkcClosedRoots) || []).slice(0, 20).forEach((root) => { shadowRoots += 1; visit(root, 1); });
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
          const origin = String(location.origin || '');
          const pathOf = (url) => {
            try { return new URL(url, location.href).pathname; } catch (e) { return ''; }
          };
          const request = (url, options) => new Promise((resolve) => {
            const xhr = new XMLHttpRequest();
            const timer = setTimeout(() => { try { xhr.abort(); } catch (e) {} }, 15000);
            xhr.open(options.method || 'GET', url, true);
            xhr.withCredentials = true;
            const headers = options.headers || {};
            Object.keys(headers).forEach((key) => { try { xhr.setRequestHeader(key, headers[key]); } catch (e) {} });
            xhr.onload = () => {
              clearTimeout(timer);
              resolve({ status: xhr.status || 0, body: xhr.responseText || '', errorName: '' });
            };
            xhr.onerror = () => {
              clearTimeout(timer);
              resolve({ status: 0, body: '', errorName: 'XMLHttpRequestError' });
            };
            xhr.onabort = () => {
              clearTimeout(timer);
              resolve({ status: 0, body: '', errorName: 'AbortError' });
            };
            try { xhr.send(options.body || null); } catch (error) {
              clearTimeout(timer);
              resolve({ status: 0, body: '', errorName: (error && error.name) || 'SendError' });
            }
          });
          function cookieValue(name) {
            const parts = String(document.cookie || '').split(';');
            for (let i = 0; i < parts.length; i++) {
              const part = parts[i].trim();
              if (part.indexOf(name + '=') === 0) return decodeURIComponent(part.slice(name.length + 1));
            }
            return '';
          }
          function tokenFromJwt(jwt) {
            try {
              const payload = jwt.split('.')[1] || '';
              const padded = payload.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((payload.length + 3) % 4);
              const json = JSON.parse(atob(padded));
              const access = json && json.disney && json.disney.token && json.disney.token.access_token;
              return access ? String(access) : '';
            } catch (e) { return ''; }
          }
          function signedInToken() {
            try {
              const one = window.CMEUtil && (window.CMEUtil.oneIdToken || (window.CMEUtil$2 && window.CMEUtil$2.oneIdToken));
              if (one && one.accessToken) return { token: String(one.accessToken), source: 'oneid' };
            } catch (e) {}
            const jwt = cookieValue('pep_jwt_token');
            const fromCookie = jwt ? tokenFromJwt(jwt) : '';
            if (fromCookie) return { token: fromCookie, source: 'session-cookie' };
            return null;
          }
          async function readClientToken() {
            const response = await request('\(DisneyURLs.clientToken)', {
              method: 'GET',
              headers: { 'Accept': 'application/json' }
            });
            // get-client-token answers POST with HTTP 405; this request stays GET.
            try {
              const json = JSON.parse(response.body || '');
              if (json && json.access_token) return String(json.access_token);
            } catch (e) {}
            return '';
          }
          const signedIn = signedInToken();
          const client = signedIn ? '' : await readClientToken();
          const token = signedIn ? signedIn.token : client;
          const tokenSource = signedIn ? signedIn.source : (client ? 'client-token' : 'none');
          function headers(extra) {
            const value = Object.assign({
              'Accept': 'application/json',
              'accept-language': 'en_US'
            }, extra || {});
            if (token) {
              value['Authorization'] = 'BEARER ' + token;
              value['x-conversation-id'] = token.slice(-20) + 'Tmkc';
            }
            return value;
          }
          function envelope(endpoint, url, response) {
            return {
              status: response.status || 0,
              body: response.body || '',
              endpoint: endpoint,
              path: pathOf(url),
              errorName: response.errorName || '',
              bytes: (response.body || '').length,
              origin: origin,
              authorized: !!token,
              tokenSource: tokenSource
            };
          }
          if (origin !== '\(DisneyURLs.origin)') {
            return JSON.stringify({
              status: 0, body: '', endpoint: 'error', path: location.pathname || '',
              errorName: 'WrongOrigin', bytes: 0, origin: origin,
              authorized: !!token, tokenSource: tokenSource
            });
          }
          const v3URL = '\(DisneyURLs.availabilityV3)';
          const v2URL = '\(DisneyURLs.availabilityV2)?' + '\(v2Query)';
          const hasSKU = !!(payload && payload.products && payload.products.length);
          let last = null;
          if (hasSKU) {
            const v3 = await request(v3URL, {
              method: 'POST',
              headers: headers({ 'Content-Type': 'application/json' }),
              body: JSON.stringify(payload)
            });
            last = envelope('v3', v3URL, v3);
            if (v3.status >= 200 && v3.status < 300 && v3.body && v3.body[0] !== '<') {
              return JSON.stringify(last);
            }
          }
          const v2 = await request(v2URL, { method: 'GET', headers: headers() });
          last = envelope('v2', v2URL, v2);
          if (v2.status >= 200 && v2.status < 300) {
            return JSON.stringify(last);
          }
          if (last && last.status === 0) {
            last.endpoint = 'error';
            last.errorName = last.errorName || 'NoResponse';
          }
          return JSON.stringify(last || {
            status: 0, body: '', endpoint: 'error', path: pathOf(v2URL),
            errorName: 'NoResponse', bytes: 0, origin: origin,
            authorized: !!token, tokenSource: tokenSource
          });
        })();
        """
    }

    static func quickBook(visualIdsJSON: String, date: String) -> String {
        """
        (async function() {
          const selected = \(visualIdsJSON);
          const targetDate = '\(date)';
          const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
          const fail = (stage, message) => finish({ ok: false, stage: stage, date: targetDate, message: message });
          function digits(value) { return String(value || '').replace(/\\D/g, ''); }
          function matchesPass(text, id) {
            if (!id) return false;
            if (text.indexOf(id) !== -1) return true;
            const idDigits = digits(id);
            const tail = idDigits.length >= 4 ? idDigits.slice(-4) : '';
            return !!tail && text.indexOf(tail) !== -1;
          }
          const steps = [];
          const note = (step) => { steps.push(step); };
          const MAX_NODES = 800;
          const MAX_DEPTH = 6;
          function collect(selector) {
            const found = [];
            const seen = [];
            let visited = 0;
            const walk = (root, depth) => {
              if (!root || depth > MAX_DEPTH || visited >= MAX_NODES || found.length >= 24) return;
              if (seen.indexOf(root) !== -1) return;
              seen.push(root);
              let nodes = [];
              try { nodes = root.querySelectorAll ? Array.from(root.querySelectorAll(selector)) : []; } catch (e) { nodes = []; }
              nodes.forEach((node) => { if (found.indexOf(node) === -1) found.push(node); });
              const children = root.children ? Array.from(root.children) : [];
              for (let i = 0; i < children.length && visited < MAX_NODES; i++) {
                visited += 1;
                const child = children[i];
                if (child && child.shadowRoot) walk(child.shadowRoot, depth + 1);
                else if (child && child.children && child.children.length) walk(child, depth);
              }
            };
            walk(document, 0);
            const closed = window.__mkcClosedRoots || [];
            for (let i = 0; i < closed.length && i < 12; i++) walk(closed[i], 1);
            note('collect ' + selector + ' found ' + found.length + ' visited ' + visited);
            return found;
          }
          function partyBoxes() {
            return collect('input[type="checkbox"], [role="checkbox"], com-checkbox');
          }
          function checked(box) {
            return !!(box.checked || box.getAttribute('aria-checked') === 'true');
          }
          function rowText(box) {
            const host = box.closest ? (box.closest('label, li, article, com-checkbox') || box.parentElement) : box.parentElement;
            const own = (box.innerText || box.textContent || '').slice(0, 240);
            const parent = (host && (host.innerText || host.textContent) || '').slice(0, 240);
            return own + ' ' + parent + ' ' + (box.value || '') + ' ' + (box.getAttribute('data-visual-id') || '');
          }
          function calendarDay() {
            const days = collect('com-calendar-date[slot="' + targetDate + '"]');
            return days.length ? days[0] : null;
          }
          const finish = (payload) => {
            payload.steps = steps.slice(0, 30);
            return JSON.stringify(payload);
          };
          async function jumpToDate() {
            for (let attempt = 0; attempt < 16; attempt++) {
              const day = calendarDay();
              if (day) {
                day.click();
                return finish({ ok: true, date: targetDate });
              }
              const nextMonth = document.querySelector('com-calendar-button#nextArrow, #nextArrow');
              if (nextMonth && attempt > 2 && attempt < 8) { nextMonth.click(); }
              await sleep(350);
            }
            return fail('calendar', 'Passes are selected, but the date calendar did not open. Choose the date on this page.');
          }

          if (calendarDay()) { return await jumpToDate(); }

          let boxes = [];
          for (let attempt = 0; attempt < 16; attempt++) {
            boxes = partyBoxes();
            const text = (document.body && document.body.innerText) || '';
            if (boxes.length && /create your party|magic key pass/i.test(text)) { break; }
            if (calendarDay()) { return await jumpToDate(); }
            await sleep(500);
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

          const next = collect('button, a, [role="button"], com-button').find((el) => {
            const label = (el.innerText || el.textContent || '').trim().slice(0, 40);
            const disabled = el.disabled || el.getAttribute('aria-disabled') === 'true';
            return !disabled && /^(next|continue)$/i.test(label);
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

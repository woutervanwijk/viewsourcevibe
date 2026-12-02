// Page-world consent helper. Injected into the in-app browser's content world
// (so it can reach CMP globals) and driven via [consentCall]. Main frame only.
// Keep this ES5-ish (no arrow functions, no let/const). `probe` has no side
// effects; only `accept`/`reject` click or call a tool API.
import 'dart:convert';

import '../detection/consent_rules.dart';

/// `window.__vsv_consent(op)` returns
/// `{tool, method, present, answered, ok}` and never throws.
String buildConsentScript() {
  final rules = StringBuffer();
  for (final (entity, api) in consentRules) {
    rules.write('    {tool: ${jsonEncode(entity.name)}, '
        'present: function() { return (${api.present}); }, '
        'isAnswered: function() { return (${api.isAnswered}); }, '
        'accept: function() { return (${api.accept}); }, '
        'reject: function() { return (${api.reject}); }},\n');
  }
  return '''
(function() {
  var ACCEPT = ${jsonEncode(consentAcceptPhrases)};
  var REJECT = ${jsonEncode(consentRejectPhrases)};
  var RULES = [
$rules  ];
  var CONTAINER_RE = /cookie|consent|gdpr|privacy|cmp/i;
  var CONSENT_WORDS = ${jsonEncode(consentContainerWords)};

  function result(tool, method, present, answered, ok) {
    return {tool: tool, method: method, present: !!present, answered: !!answered, ok: !!ok};
  }
  function safe(fn) { try { return fn(); } catch (e) { return undefined; } }

  function findRule() {
    for (var i = 0; i < RULES.length; i++) {
      if (safe(RULES[i].present)) return RULES[i];
    }
    return null;
  }
  function ruleByTool(name) {
    for (var i = 0; i < RULES.length; i++) if (RULES[i].tool === name) return RULES[i];
    return null;
  }

  // Mirrors matchConsentButton in consent_rules.dart.
  function normalise(t) {
    return String(t || '').toLowerCase().replace(/\\s+/g, ' ').replace(/[\\s.!\\u2192]+\$/, '').trim();
  }
  function textOf(el) {
    var t = el.innerText;
    if (!t || !t.trim()) t = el.textContent;
    if (!t || !t.trim()) t = el.getAttribute('aria-label') || el.value || '';
    return normalise(t);
  }
  function isVisible(el) {
    var r = el.getBoundingClientRect();
    if (!r || r.width === 0 || r.height === 0) return false;
    var s = window.getComputedStyle(el);
    return s.display !== 'none' && s.visibility !== 'hidden';
  }
  function isEnabled(el) {
    return !el.disabled && el.getAttribute('aria-disabled') !== 'true';
  }
  function idAndClass(n) {
    var id = typeof n.id === 'string' ? n.id : '';
    var cls = typeof n.className === 'string' ? n.className : '';
    return id + ' ' + cls;
  }
  function hasConsentWord(t) {
    t = String(t || '').toLowerCase();
    for (var i = 0; i < CONSENT_WORDS.length; i++) {
      if (t.indexOf(CONSENT_WORDS[i]) >= 0) return true;
    }
    return false;
  }
  function isTop(n) { return !n || n === document.body || n === document.documentElement; }
  // An ancestor named after consent first; otherwise a fixed or sticky one
  // whose id, class or text is about consent (not a newsletter, age gate or
  // sticky header).
  function containerOf(el) {
    var n;
    for (n = el; !isTop(n); n = n.parentElement) {
      if (CONTAINER_RE.test(idAndClass(n))) return n;
    }
    for (n = el; !isTop(n); n = n.parentElement) {
      var pos = window.getComputedStyle(n).position;
      if ((pos === 'fixed' || pos === 'sticky') &&
          (hasConsentWord(idAndClass(n)) || hasConsentWord(n.innerText || n.textContent))) return n;
    }
    return null;
  }
  function findButton(phrases) {
    var els = document.querySelectorAll('button, [role=button], a');
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (phrases.indexOf(textOf(el)) < 0) continue;
      if (!isVisible(el) || !isEnabled(el)) continue;
      var c = containerOf(el);
      if (c) return {el: el, container: c};
    }
    return null;
  }
  function containerGone(c) {
    if (!document.documentElement.contains(c)) return true;
    var r = c.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) return true;
    var s = window.getComputedStyle(c);
    return s.display === 'none' || s.visibility === 'hidden';
  }

  function probe() {
    var rule = findRule();
    if (rule) return result(rule.tool, 'api', true, safe(rule.isAnswered), true);
    if (findButton(ACCEPT) || findButton(REJECT)) return result(null, 'button', false, false, true);
    return result(null, null, false, false, false);
  }

  function act(op) {
    var rule = findRule();
    if (rule) {
      var ok = true;
      try { rule[op](); } catch (e) { ok = false; }
      window.__vsv_consent_last = {via: 'api', tool: rule.tool};
      return result(rule.tool, 'api', true, safe(rule.isAnswered), ok);
    }
    var b = findButton(op === 'accept' ? ACCEPT : REJECT);
    if (!b) return result(null, null, false, false, false);
    // Confirmation needs the dialog to go from visible to gone.
    window.__vsv_consent_last = {via: 'button', el: b.el, container: b.container,
        wasVisible: !containerGone(b.container)};
    b.el.click();
    return result(null, 'button', false, false, true);
  }

  function check() {
    var last = window.__vsv_consent_last;
    if (last && last.via === 'api') {
      var r = ruleByTool(last.tool);
      if (r) return result(r.tool, 'api', true, safe(r.isAnswered), true);
    } else if (last && last.via === 'button') {
      return result(null, 'button', false,
          last.wasVisible && containerGone(last.container), true);
    }
    var rule = findRule();
    if (rule) return result(rule.tool, 'api', true, safe(rule.isAnswered), true);
    return result(null, null, false, false, false);
  }

  window.__vsv_consent = function(op) {
    try {
      if (op === 'probe') return probe();
      if (op === 'accept' || op === 'reject') return act(op);
      if (op === 'check') return check();
    } catch (e) {}
    return result(null, null, false, false, false);
  };
})();
''';
}

/// Expression that runs [op] (`probe`, `accept`, `reject`, `check`) in the page.
String consentCall(String op) =>
    'window.__vsv_consent && window.__vsv_consent(${jsonEncode(op)})';

(function () {
  if (window.__pyrAF) return 'ready';
  function visible(e) {
    var r = e.getBoundingClientRect();
    return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden';
  }
  function setVal(el, v) {
    var proto = Object.getPrototypeOf(el);
    var d = Object.getOwnPropertyDescriptor(proto, 'value');
    if (d && d.set) d.set.call(el, v); else el.value = v;
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function loginFields() {
    var pw = Array.prototype.filter.call(document.querySelectorAll('input[type=password]'), visible)[0];
    if (!pw) return null;
    var inputs = Array.prototype.filter.call((pw.form || document).querySelectorAll('input'), function (i) {
      return visible(i) && /^(text|email|tel|)$/.test(i.type || '');
    });
    var user = null;
    for (var i = 0; i < inputs.length; i++) { if (inputs[i].compareDocumentPosition(pw) & 4) user = inputs[i]; }
    return { user: user, pw: pw };
  }
  window.__pyrAF = {
    read: function () {
      var f = loginFields();
      if (!f || !f.pw.value) return null;
      return { url: location.origin, username: f.user ? f.user.value : '', password: f.pw.value };
    },
    hasLogin: function () { return !!loginFields(); },
    fill: function (u, p) {
      var f = loginFields();
      if (!f) return false;
      if (f.user) setVal(f.user, u);
      setVal(f.pw, p);
      return true;
    },
    fillProfile: function (m) {
      var map = { name: 'name', 'given-name': 'given', 'family-name': 'family', email: 'email', tel: 'tel', 'street-address': 'street',
        'postal-code': 'zip', 'address-level2': 'city', 'country-name': 'country', organization: 'org',
        'cc-name': 'ccName', 'cc-number': 'ccNumber', 'cc-exp': 'ccExp', 'cc-csc': 'ccCsc' };
      var n = 0;
      document.querySelectorAll('input,select,textarea').forEach(function (el) {
        var ac = (el.getAttribute('autocomplete') || '').split(' ').pop();
        var key = map[ac];
        if (key && m[key] && visible(el)) { setVal(el, m[key]); n++; }
      });
      return n;
    }
  };
  return 'ready';
})()

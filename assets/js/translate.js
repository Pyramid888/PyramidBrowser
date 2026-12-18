(function () {
  if (window.__pyrTr) return 'ready';
  var nodes = [], originals = new Map();
  var skip = /^(SCRIPT|STYLE|NOSCRIPT|CODE|PRE|TEXTAREA|INPUT|SVG|MATH)$/;
  window.__pyrTr = {
    lang: function () {
      var l = (document.documentElement.lang || document.querySelector('meta[http-equiv="content-language"]') && document.querySelector('meta[http-equiv="content-language"]').content || '').toLowerCase();
      return l.split('-')[0];
    },
    collect: function () {
      nodes = [];
      var w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
        acceptNode: function (n) {
          var p = n.parentNode;
          if (!p || skip.test(p.nodeName) || p.isContentEditable) return NodeFilter.FILTER_REJECT;
          if (!/\S{2,}/.test(n.nodeValue)) return NodeFilter.FILTER_REJECT;
          var cs = p.nodeType === 1 ? getComputedStyle(p) : null;
          if (cs && (cs.display === 'none' || cs.visibility === 'hidden')) return NodeFilter.FILTER_REJECT;
          return NodeFilter.FILTER_ACCEPT;
        }
      });
      while (w.nextNode()) nodes.push(w.currentNode);
      return nodes.map(function (n) { return n.nodeValue.trim(); });
    },
    apply: function (arr, from) {
      for (var i = 0; i < arr.length && from + i < nodes.length; i++) {
        var n = nodes[from + i];
        if (!arr[i]) continue;
        if (!originals.has(n)) originals.set(n, n.nodeValue);
        var lead = (n.nodeValue.match(/^\s*/) || [''])[0], trail = (n.nodeValue.match(/\s*$/) || [''])[0];
        n.nodeValue = lead + arr[i] + trail;
      }
      return nodes.length;
    },
    restore: function () {
      originals.forEach(function (v, n) { n.nodeValue = v; });
      originals.clear();
      return 1;
    },
    sample: function () {
      return (document.body ? document.body.innerText : '').slice(0, 600);
    }
  };
  return 'ready';
})()

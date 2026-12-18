(function () {
  try {
    var a = new Readability(document.cloneNode(true)).parse();
    if (a && a.textContent) return (a.title ? a.title + '. ' : '') + a.textContent.replace(/\s+/g, ' ').trim();
  } catch (e) {}
  return (document.body ? document.body.innerText : '').replace(/\s+/g, ' ').trim();
})()

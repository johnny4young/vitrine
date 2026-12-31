(function () {
  document.querySelectorAll('.cli-copy').forEach(function (button) {
    button.addEventListener('click', function () {
      var codeElement = button.parentElement && button.parentElement.querySelector('code');
      var code = codeElement ? codeElement.textContent : '';
      if (!code || !navigator.clipboard || typeof navigator.clipboard.writeText !== 'function') {
        return;
      }
      navigator.clipboard.writeText(code).then(
        function () {
          button.textContent = button.dataset.copiedLabel;
          button.classList.add('copied');
          window.setTimeout(function () {
            button.textContent = button.dataset.copyLabel;
            button.classList.remove('copied');
          }, 1600);
        },
        function () {}
      );
    });
  });

  var search = document.getElementById('cli-search');
  var cards = Array.from(document.querySelectorAll('[data-search-card]'));
  var sections = Array.from(document.querySelectorAll('[data-search-section]'));
  var count = document.getElementById('cli-result-count');
  var empty = document.getElementById('cli-no-results');

  function normalize(value) {
    return value.toLocaleLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
  }

  function filter() {
    var query = normalize(search.value.trim());
    var terms = query.split(/\s+/).filter(Boolean);
    var visible = 0;

    cards.forEach(function (card) {
      var haystack = normalize(card.dataset.search || card.textContent);
      var matches = terms.every(function (term) { return haystack.includes(term); });
      card.hidden = !matches;
      if (matches) {
        visible += 1;
        if (query && card.tagName === 'DETAILS') card.open = true;
      }
    });

    sections.forEach(function (section) {
      section.hidden = !section.querySelector('[data-search-card]:not([hidden])');
    });

    count.textContent = String(visible);
    empty.hidden = visible !== 0;
  }

  search.addEventListener('input', filter);
  document.addEventListener('keydown', function (event) {
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
      event.preventDefault();
      search.focus();
      search.select();
    }
    if (event.key === 'Escape' && document.activeElement === search) {
      search.value = '';
      filter();
      search.blur();
    }
  });
  filter();
})();

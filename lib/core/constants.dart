class SearchEngine {
  final String id;
  final String name;
  final String searchUrl;
  final String suggestUrl;
  const SearchEngine(this.id, this.name, this.searchUrl, this.suggestUrl);
  String searchFor(String q) => searchUrl.replaceAll('%s', Uri.encodeQueryComponent(q));
  String suggestFor(String q) => suggestUrl.replaceAll('%s', Uri.encodeQueryComponent(q));
}

const List<SearchEngine> kSearchEngines = [
  SearchEngine('ddg', 'DuckDuckGo', 'https://duckduckgo.com/?q=%s', 'https://duckduckgo.com/ac/?q=%s&type=list'),
  SearchEngine('startpage', 'Startpage', 'https://www.startpage.com/do/search?q=%s', 'https://duckduckgo.com/ac/?q=%s&type=list'),
  SearchEngine('brave', 'Brave Search', 'https://search.brave.com/search?q=%s', 'https://search.brave.com/api/suggest?q=%s'),
  SearchEngine('qwant', 'Qwant', 'https://www.qwant.com/?q=%s', 'https://api.qwant.com/v3/suggest?q=%s&locale=fr_FR'),
  SearchEngine('ecosia', 'Ecosia', 'https://www.ecosia.org/search?q=%s', 'https://ac.ecosia.org/autocomplete?q=%s&type=list'),
  SearchEngine('google', 'Google', 'https://www.google.com/search?q=%s', 'https://suggestqueries.google.com/complete/search?client=firefox&q=%s'),
];

SearchEngine searchEngineById(String id) =>
    kSearchEngines.firstWhere((e) => e.id == id, orElse: () => kSearchEngines.first);

class DohProvider {
  final String id;
  final String name;
  final String uri;
  const DohProvider(this.id, this.name, this.uri);
}

const List<DohProvider> kDohProviders = [
  DohProvider('off', 'Désactivé (DNS du système)', ''),
  DohProvider('cloudflare', 'Cloudflare', 'https://mozilla.cloudflare-dns.com/dns-query'),
  DohProvider('quad9', 'Quad9', 'https://dns.quad9.net/dns-query'),
  DohProvider('mullvad', 'Mullvad', 'https://dns.mullvad.net/dns-query'),
  DohProvider('nextdns', 'NextDNS', 'https://dns.nextdns.io/dns-query'),
];

DohProvider dohById(String id) => kDohProviders.firstWhere((d) => d.id == id, orElse: () => kDohProviders.first);

const String kEasyListUrl = 'https://easylist.to/easylist/easylist.txt';
const String kEasyPrivacyUrl = 'https://easylist.to/easylist/easyprivacy.txt';
const String kNewsFeedUrl = 'https://www.lemonde.fr/rss/une.xml';

const String kDesktopUserAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15';

const String kHomeUrl = 'pyramid://home';

class QuickLink {
  final String title;
  final String url;
  const QuickLink(this.title, this.url);
}

const List<QuickLink> kDefaultQuickLinks = [
  QuickLink('DuckDuckGo', 'https://duckduckgo.com'),
  QuickLink('Wikipédia', 'https://fr.wikipedia.org'),
  QuickLink('YouTube', 'https://www.youtube.com'),
  QuickLink('GitHub', 'https://github.com'),
  QuickLink('Mozilla', 'https://www.mozilla.org'),
  QuickLink('Reddit', 'https://www.reddit.com'),
  QuickLink('OpenStreetMap', 'https://www.openstreetmap.org'),
  QuickLink('Proton Mail', 'https://proton.me/mail'),
];

class AppIdentity {
  static const name = 'StrasseBrowser';
  static const secretMarker = 'secret';
}

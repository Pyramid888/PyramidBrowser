import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../core/constants.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../data/models.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import 'common.dart';
import '../../services/i18n.dart';

class PyramidLogo extends StatelessWidget {
  final double size;
  const PyramidLogo({super.key, this.size = 64});
  @override
  Widget build(BuildContext context) => CustomPaint(size: Size(size, size), painter: _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final left = Path()
      ..moveTo(s.width * 0.5, s.height * 0.06)
      ..lineTo(s.width * 0.04, s.height * 0.92)
      ..lineTo(s.width * 0.5, s.height * 0.78)
      ..close();
    final right = Path()
      ..moveTo(s.width * 0.5, s.height * 0.06)
      ..lineTo(s.width * 0.96, s.height * 0.92)
      ..lineTo(s.width * 0.5, s.height * 0.78)
      ..close();
    canvas.drawPath(
        left,
        Paint()
          ..shader = const LinearGradient(colors: [PyramidColors.pink, PyramidColors.orange], begin: Alignment.topLeft, end: Alignment.bottomRight)
              .createShader(Offset.zero & s));
    canvas.drawPath(
        right,
        Paint()
          ..shader = const LinearGradient(colors: [PyramidColors.violet, PyramidColors.violetDeep], begin: Alignment.topRight, end: Alignment.bottomLeft)
              .createShader(Offset.zero & s));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class NewsItem {
  final String title;
  final String link;
  const NewsItem(this.title, this.link);
}

final newsProvider = FutureProvider.autoDispose<List<NewsItem>>((ref) async {
  try {
    final r = await http.get(Uri.parse(kNewsFeedUrl)).timeout(const Duration(seconds: 6));
    if (r.statusCode != 200) return const [];
    final body = r.body;
    final items = <NewsItem>[];
    for (final chunk in body.split('<item>').skip(1)) {
      final t = RegExp(r'<title>(?:<!\[CDATA\[)?(.*?)(?:\]\]>)?</title>', dotAll: true).firstMatch(chunk)?.group(1)?.trim();
      final l = RegExp(r'<link>(?:<!\[CDATA\[)?(.*?)(?:\]\]>)?</link>', dotAll: true).firstMatch(chunk)?.group(1)?.trim();
      if (t != null && l != null && t.isNotEmpty) {
        items.add(NewsItem(t.replaceAll('&amp;', '&').replaceAll('&#039;', "'").replaceAll('&quot;', '"'), l));
      }
      if (items.length >= 6) break;
    }
    return items;
  } catch (_) {
    return const [];
  }
});

class _QuickTile {
  final String title;
  final String url;
  final int? bookmarkId;
  const _QuickTile(this.title, this.url, this.bookmarkId);
}

final _quickTilesProvider = FutureProvider.autoDispose<List<_QuickTile>>((ref) async {
  final root = await ref.watch(bookmarkRepoProvider).children(null);
  final favs = root.where((b) => !b.isFolder).take(8).map((b) => _QuickTile(b.title, b.url, b.id)).toList();
  if (favs.isNotEmpty) return favs;
  return kDefaultQuickLinks.map((q) => _QuickTile(q.title, q.url, null)).toList();
});

class QuickAccessGrid extends ConsumerWidget {
  final int columns;
  final bool large;
  const QuickAccessGrid({super.key, this.columns = 4, this.large = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = ref.watch(_quickTilesProvider);
    final nb = ref.read(browserProvider.notifier);
    return tiles.when(
      loading: () => const SizedBox(height: 100),
      error: (_, __) => const SizedBox.shrink(),
      data: (list) => Wrap(
        alignment: WrapAlignment.center,
        spacing: large ? 22 : 8,
        runSpacing: 14,
        children: [
          for (final t in list)
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => nb.navigate(t.url),
              onLongPress: t.bookmarkId == null
                  ? null
                  : () async {
                      if (await confirmDialog(context, 'Retirer', 'Retirer « ${t.title} » de l\'accès rapide ?', action: 'Retirer')) {
                        await ref.read(bookmarkRepoProvider).delete(t.bookmarkId!);
                        ref.invalidate(_quickTilesProvider);
                      }
                    },
              child: SizedBox(
                width: large ? 92 : 76,
                child: Column(children: [
                  Container(
                    width: large ? 64 : 56,
                    height: large ? 64 : 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Theme.of(context).brightness == Brightness.dark ? Colors.white10 : Colors.white,
                      borderRadius: BorderRadius.circular(large ? 18 : 28),
                      boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 2))],
                    ),
                    child: FaviconView(url: t.url, size: large ? 34 : 30),
                  ),
                  const SizedBox(height: 6),
                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                ]),
              ),
            ),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () async {
              final url = await promptText(context, 'Ajouter un site', hint: 'https://…');
              if (url == null || url.trim().isEmpty) return;
              final full = resolveInput(url, ref.read(settingsProvider).engine);
              await ref.read(bookmarkRepoProvider).add(title: hostOf(full).replaceFirst('www.', ''), url: full);
              ref.invalidate(_quickTilesProvider);
              ref.invalidate(allBookmarksProvider);
            },
            child: SizedBox(
              width: large ? 92 : 76,
              child: Column(children: [
                Container(
                  width: large ? 64 : 56,
                  height: large ? 64 : 56,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(large ? 18 : 28),
                  ),
                  child: Icon(Icons.add_rounded, color: Theme.of(context).colorScheme.primary),
                ),
                const SizedBox(height: 6),
                const Text('Ajouter', style: TextStyle(fontSize: 12)),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class PrivacyStatsCard extends ConsumerWidget {
  const PrivacyStatsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(statsProvider);
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Theme.of(context).brightness == Brightness.dark ? Colors.white10 : Colors.white, borderRadius: BorderRadius.circular(24)),
      child: stats.when(
        loading: () => const SizedBox(height: 120),
        error: (_, __) => const SizedBox(height: 120),
        data: (st) {
          final maxV = st.week.fold<int>(1, (a, b) => b > a ? b : a);
          const days = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
          final now = DateTime.now();
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.shield_rounded, color: cs.primary),
              const SizedBox(width: 8),
              Text('Protection', style: Theme.of(context).textTheme.titleSmall),
            ]),
            const SizedBox(height: 8),
            Text('${st.today} traqueurs bloqués aujourd\'hui', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            Text('${st.total} au total', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 14),
            SizedBox(
              height: 78,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        height: 8 + 52 * (st.week[i] / maxV),
                        decoration: BoxDecoration(
                          color: i == 6 ? cs.primary : cs.primary.withOpacity(0.45),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(days[now.subtract(Duration(days: 6 - i)).weekday - 1], style: const TextStyle(fontSize: 11)),
                    ]),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

class NewsCard extends ConsumerWidget {
  const NewsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = ref.watch(newsProvider);
    final nb = ref.read(browserProvider.notifier);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
      decoration: BoxDecoration(color: Theme.of(context).brightness == Brightness.dark ? Colors.white10 : Colors.white, borderRadius: BorderRadius.circular(24)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.newspaper_rounded, size: 20),
          const SizedBox(width: 8),
          Text('Actualités', style: Theme.of(context).textTheme.titleSmall),
          const Spacer(),
          IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.refresh_rounded, size: 18), onPressed: () => ref.invalidate(newsProvider)),
        ]),
        news.when(
          loading: () => const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
          error: (_, __) => const SizedBox.shrink(),
          data: (items) => items.isEmpty
              ? const Padding(padding: EdgeInsets.all(12), child: Text('Actualités indisponibles hors connexion.'))
              : Column(children: [
                  for (final n in items)
                    InkWell(
                      onTap: () => nb.navigate(n.link),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(children: [
                          Expanded(child: Text(n.title, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        ]),
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}

/// Page d'accueil (onglet vide). Variante mobile (accès rapide) et variante bureau (style Firefox).
class HomeView extends ConsumerWidget {
  final bool desktop;
  const HomeView({super.key, required this.desktop});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(browserProvider).active;
    final secret = tab?.isSecret ?? false;
    if (secret) return const _SecretHome();
    return desktop ? _DesktopHome() : const _MobileHome();
  }
}

class _MobileHome extends StatelessWidget {
  const _MobileHome();
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(16, 32, 16, 24), children: const [
        Center(child: PyramidLogo(size: 56)),
        SizedBox(height: 8),
        Center(child: Text('PyramidBrowser', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
        SizedBox(height: 28),
        QuickAccessGrid(),
        SizedBox(height: 28),
        PrivacyStatsCard(),
        SizedBox(height: 14),
        NewsCard(),
      ]);
}

class _SecretHome extends StatelessWidget {
  const _SecretHome();
  @override
  Widget build(BuildContext context) => Container(
        color: PyramidColors.secretBg,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: const [
          Icon(Icons.visibility_off_rounded, size: 64, color: PyramidColors.secretAccent),
          SizedBox(height: 16),
          Text('Mode Secret', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white)),
          SizedBox(height: 10),
          Text(
            "Les cookies, l'historique et les données de site de ces onglets sont isolés et effacés dès leur fermeture.",
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
        ]),
      );
}

class _DesktopHome extends ConsumerStatefulWidget {
  @override
  ConsumerState<_DesktopHome> createState() => _DesktopHomeState();
}

class _DesktopHomeState extends ConsumerState<_DesktopHome> {
  final TextEditingController _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final engine = ref.watch(settingsProvider).engine;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark ? [const Color(0xFF2A1B52), const Color(0xFF1C1B22)] : [const Color(0xFFF3EEFF), Colors.white],
        ),
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(children: [
              const PyramidLogo(size: 72),
              const SizedBox(height: 18),
              Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(30),
                color: dark ? PyramidColors.toolbarDark : Colors.white,
                child: TextField(
                  controller: _c,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Rechercher avec ${engine.name} ou saisir une adresse',
                    prefixIcon: const Icon(Icons.search_rounded),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(vertical: 18),
                  ),
                  onSubmitted: (v) => ref.read(browserProvider.notifier).navigate(v),
                ),
              ),
              const SizedBox(height: 34),
              const QuickAccessGrid(large: true),
              const SizedBox(height: 34),
              const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: PrivacyStatsCard()),
                SizedBox(width: 16),
                Expanded(child: NewsCard()),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Upgrades known music CDN thumbnail URLs to HD variants without touching
/// local paths, unknown hosts, or URLs that are already high resolution.
String upgradeArtworkUrl(
  String url, {
  bool allowSpeculativeYouTube = true,
}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return trimmed;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return trimmed;
  }

  final host = uri.host.toLowerCase();

  // JioSaavn CDN: e.g. ...-150x150.jpg / ..._50x50.jpg -> ...-500x500.jpg
  if (host.contains('saavncdn.com')) {
    return trimmed.replaceFirstMapped(
      RegExp(
        r'([_-])(\d{2,4})x(\d{2,4})(?=\.(?:jpg|jpeg|webp|png)(?:$|\?))',
        caseSensitive: false,
      ),
      (m) {
        final w = int.tryParse(m[2] ?? '') ?? 0;
        final h = int.tryParse(m[3] ?? '') ?? 0;
        if (w >= 500 && h >= 500) return m[0]!;
        return '${m[1]}500x500';
      },
    );
  }

  // YouTube Music / Google user content CDN:
  // e.g. ...=w120-h120-l90-rj -> ...=w1200-h1200-l90-rj
  //      ...=s120-c-k-c0x00ffffff-no-rj -> ...=s1200-c-k-c0x00ffffff-no-rj
  if (host.contains('googleusercontent.com') || host.contains('ggpht.com')) {
    var out = trimmed.replaceFirstMapped(
      RegExp(r'([=&?])w(\d+)-h(\d+)(?=[-&?#]|$)'),
      (m) {
        final w = int.tryParse(m[2] ?? '') ?? 0;
        final h = int.tryParse(m[3] ?? '') ?? 0;
        if (w >= 1200 && h >= 1200) return m[0]!;
        return '${m[1]}w1200-h1200';
      },
    );
    if (out == trimmed) {
      out = trimmed.replaceFirstMapped(
        RegExp(r'([=&?])s(\d+)(?=[-&?#]|$)'),
        (m) {
          final s = int.tryParse(m[2] ?? '') ?? 0;
          if (s >= 1200) return m[0]!;
          return '${m[1]}s1200';
        },
      );
    }
    return out;
  }

  // Spotify CDN: 64px (4851) / 300px (1e02) -> 640px (b273)
  if (host.contains('scdn.co')) {
    return trimmed.replaceFirst(
      RegExp(r'ab67616d0000(?:4851|1e02)'),
      'ab67616d0000b273',
    );
  }

  // Apple Music CDN: .../100x100bb.jpg -> .../1200x1200bb.jpg
  if (host.contains('mzstatic.com')) {
    return trimmed.replaceFirstMapped(
      RegExp(
        r'/(\d{2,4})x(\d{2,4})([a-z]{0,4})\.(jpg|jpeg|webp|png)(?=$|\?)',
        caseSensitive: false,
      ),
      (m) {
        final w = int.tryParse(m[1] ?? '') ?? 0;
        final h = int.tryParse(m[2] ?? '') ?? 0;
        if (w >= 1000 && h >= 1000) return m[0]!;
        return '/1200x1200${m[3] ?? ''}.${m[4]}';
      },
    );
  }

  // Deezer CDN: .../250x250-... -> .../1000x1000-...
  if (host.contains('dzcdn.net')) {
    return trimmed.replaceFirstMapped(
      RegExp(r'/(\d{2,4})x(\d{2,4})-(?=[0-9a-z])', caseSensitive: false),
      (m) {
        final w = int.tryParse(m[1] ?? '') ?? 0;
        final h = int.tryParse(m[2] ?? '') ?? 0;
        if (w >= 1000 && h >= 1000) return m[0]!;
        return '/1000x1000-';
      },
    );
  }

  // SoundCloud CDN: ...-large.jpg / ...-t200x200.jpg -> ...-t500x500.jpg
  if (host.contains('sndcdn.com')) {
    return trimmed.replaceFirstMapped(
      RegExp(
        r'-(?:large|badge|small|tiny|t(?:67x67|120x120|200x200|300x300))(?=\.(?:jpg|jpeg|png|webp)(?:$|\?))',
        caseSensitive: false,
      ),
      (_) => '-t500x500',
    );
  }

  // Standard YouTube video thumbnails: only upgrade when caller has a fallback
  // (LoadImageCached), because older videos can return 404 for maxresdefault.
  if (allowSpeculativeYouTube &&
      (host == 'i.ytimg.com' ||
          host == 'img.youtube.com' ||
          host.endsWith('.ytimg.com'))) {
    return trimmed.replaceFirst(
      RegExp(
        r'/(?:default|mqdefault|hqdefault|sddefault)\.(jpg|webp)(?=$|\?)',
        caseSensitive: false,
      ),
      '/maxresdefault.jpg',
    );
  }

  return trimmed;
}

/// Picks the highest-quality available URL (`high` -> `url` -> `low`) and
/// upgrades known CDN thumbnail sizing parameters to HD.
String bestArtworkUrl({
  String? high,
  String? url,
  String? low,
  bool allowSpeculativeYouTube = true,
}) {
  final raw = (high != null && high.trim().isNotEmpty)
      ? high.trim()
      : (url != null && url.trim().isNotEmpty)
          ? url.trim()
          : (low?.trim() ?? '');
  if (raw.isEmpty) return '';
  return upgradeArtworkUrl(
    raw,
    allowSpeculativeYouTube: allowSpeculativeYouTube,
  );
}

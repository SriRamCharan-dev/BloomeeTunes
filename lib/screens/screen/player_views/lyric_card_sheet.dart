import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/screens/screen/player_views/lyric_card_models.dart';
import 'package:Bloomee/screens/widgets/share_png_helper.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Modal bottom sheet allowing users to preview, restyle (`Recording Glass`,
/// `Obsidian Minimal`, `Vibrant Glow`), resize (`9:16` / `1:1`), copy, and
/// export a 3× DPI PNG Lyric Card.
class LyricCardSheet extends StatefulWidget {
  final List<String> lines;
  final String title;
  final String artist;
  final String artworkUrl;
  final String? fallbackArtworkUrl;
  final WrappedPalette? initialPalette;

  const LyricCardSheet({
    super.key,
    required this.lines,
    required this.title,
    required this.artist,
    this.artworkUrl = '',
    this.fallbackArtworkUrl,
    this.initialPalette,
  });

  static Future<void> open(
    BuildContext context, {
    required List<String> lines,
    required String title,
    required String artist,
    String artworkUrl = '',
    String? fallbackArtworkUrl,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xF2100C16),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => LyricCardSheet(
        lines: lines,
        title: title,
        artist: artist,
        artworkUrl: artworkUrl,
        fallbackArtworkUrl: fallbackArtworkUrl,
      ),
    );
  }

  @override
  State<LyricCardSheet> createState() => _LyricCardSheetState();
}

class _LyricCardSheetState extends State<LyricCardSheet> {
  final GlobalKey _posterKey = GlobalKey();
  LyricCardFormat _format = LyricCardFormat.story9x16;
  LyricCardStyle _style = LyricCardStyle.recordingGlass;
  late WrappedPalette _palette =
      widget.initialPalette ?? WrappedPalette.eclipse;
  VoidCallback? _cancelPalette;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _resolvePalette();
  }

  void _resolvePalette() {
    if (widget.initialPalette != null) return;
    final key = widget.artworkUrl.isNotEmpty
        ? widget.artworkUrl
        : (widget.fallbackArtworkUrl ?? '');
    if (key.isEmpty) return;

    final cached = AmbientPaletteCache.get(key);
    if (cached != null) {
      _palette = WrappedPalette.fromAmbient(cached);
      return;
    }

    AmbientPaletteCache.resolve(
      widget.artworkUrl,
      fallbackUrl: widget.fallbackArtworkUrl,
      onCancelReady: (cancel) => _cancelPalette = cancel,
    ).then((resolved) {
      if (!mounted) return;
      setState(() => _palette = WrappedPalette.fromAmbient(resolved));
    });
  }

  @override
  void dispose() {
    _cancelPalette?.call();
    super.dispose();
  }

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await captureAndShareBoundaryPng(
        boundaryKey: _posterKey,
        filePrefix: 'bloomee_lyrics_${_format.name}',
        subject: '${widget.title} — ${widget.artist}',
        errorMessage: 'Could not share lyric card',
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _copy() async {
    final text =
        '${widget.lines.join('\n')}\n\n— ${widget.title}, ${widget.artist}';
    await Clipboard.setData(ClipboardData(text: text));
    SnackbarService.showMessage('Copied lyric quote');
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom + 14;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: Colors.white.withValues(alpha: 0.24),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Share Lyric Card',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: AppTheme.primaryColor1,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.48,
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.contain,
                child: RepaintBoundary(
                  key: _posterKey,
                  child: LyricCardPoster(
                    lines: widget.lines,
                    title: widget.title,
                    artist: widget.artist,
                    artworkUrl: widget.artworkUrl,
                    fallbackArtworkUrl: widget.fallbackArtworkUrl,
                    format: _format,
                    style: _style,
                    palette: _palette,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final fmt in LyricCardFormat.values)
                _ChoicePill(
                  key: ValueKey('lyric_format_${fmt.name}'),
                  label: fmt.label,
                  active: fmt == _format,
                  accent: _palette.accent,
                  onTap: () => setState(() => _format = fmt),
                ),
              const SizedBox(width: 4),
              for (final st in LyricCardStyle.values)
                _ChoicePill(
                  key: ValueKey('lyric_style_${st.name}'),
                  label: st.label,
                  active: st == _style,
                  accent: _palette.accent,
                  onTap: () => setState(() => _style = st),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              AfterglowIconButton(
                icon: Icons.copy_rounded,
                tooltip: 'Copy text',
                glassPill: true,
                size: 46,
                iconSize: 20,
                onPressed: _copy,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AfterglowPressSurface(
                  key: const ValueKey('lyric_share_png_button'),
                  borderRadius: BorderRadius.circular(999),
                  pressScale: 0.96,
                  onTap: _sharing ? null : _share,
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: LinearGradient(
                        colors: [_palette.accent, _palette.rimSecondary],
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _sharing
                              ? Icons.hourglass_top_rounded
                              : Icons.ios_share_rounded,
                          size: 18,
                          color: const Color(0xFF130E18),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _sharing ? 'Preparing PNG…' : 'Share PNG',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Unageo',
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF130E18),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  const _ChoicePill({
    super.key,
    required this.label,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(999),
      pressScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active
              ? accent.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.06),
          border: Border.all(
            color: active
                ? accent.withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.14),
            width: 0.9,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'Unageo',
            fontSize: 12,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? AppTheme.primaryColor1 : Colors.white70,
          ),
        ),
      ),
    );
  }
}

/// High-DPI exportable lyric card rendered cleanly for both `9:16` Story and
/// `1:1` Square formats across all 3 visual themes.
class LyricCardPoster extends StatelessWidget {
  final List<String> lines;
  final String title;
  final String artist;
  final String artworkUrl;
  final String? fallbackArtworkUrl;
  final LyricCardFormat format;
  final LyricCardStyle style;
  final WrappedPalette palette;

  const LyricCardPoster({
    super.key,
    required this.lines,
    required this.title,
    required this.artist,
    this.artworkUrl = '',
    this.fallbackArtworkUrl,
    required this.format,
    required this.style,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final isSquare = format == LyricCardFormat.square1x1;
    final quoteFontSize = switch (lines.length) {
      1 => isSquare ? 24.0 : 28.0,
      2 => isSquare ? 21.0 : 25.0,
      3 => isSquare ? 18.0 : 22.0,
      _ => isSquare ? 16.5 : 19.5,
    };

    final BoxDecoration outerBg = switch (style) {
      LyricCardStyle.recordingGlass => BoxDecoration(
          color: const Color(0xFF0B090E),
          gradient: RadialGradient(
            center: const Alignment(-0.7, -0.75),
            radius: 1.4,
            colors: [
              palette.glow.withValues(alpha: 0.68),
              palette.spill.withValues(alpha: 0.34),
              const Color(0xFF0B090E),
            ],
            stops: const [0.0, 0.45, 1.0],
          ),
        ),
      LyricCardStyle.obsidianMinimal => const BoxDecoration(
          color: Color(0xFF0B090E),
        ),
      LyricCardStyle.vibrantGlow => BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              palette.glow,
              palette.spill,
              Color.lerp(palette.accent, const Color(0xFF1A1026), 0.55)!,
            ],
          ),
        ),
    };

    final BoxDecoration innerCard = switch (style) {
      LyricCardStyle.recordingGlass => BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          color: const Color(0xA6130F1A),
          border: Border.all(
            color: palette.rimSecondary.withValues(alpha: 0.42),
            width: 1.15,
          ),
        ),
      LyricCardStyle.obsidianMinimal => BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: const Color(0xFF100D14),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.12),
            width: 0.9,
          ),
        ),
      LyricCardStyle.vibrantGlow => BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          color: Colors.black.withValues(alpha: 0.24),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.26),
            width: 1.0,
          ),
        ),
    };

    return Container(
      width: format.logicalWidth,
      height: format.logicalHeight,
      padding: EdgeInsets.all(isSquare ? 20 : 24),
      decoration: outerBg,
      child: Container(
        padding: EdgeInsets.all(isSquare ? 20 : 24),
        decoration: innerCard,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AfterglowArtworkBox(
                  imageUrl: artworkUrl,
                  fallbackUrl: fallbackArtworkUrl,
                  width: isSquare ? 42 : 50,
                  height: isSquare ? 42 : 50,
                  radius: 11,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryColor1,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Gilroy',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Spacer(),
            if (style == LyricCardStyle.obsidianMinimal)
              Container(
                width: 34,
                height: 3,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: palette.accent,
                ),
              ),
            Text(
              lines.join('\n'),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Unageo',
                fontSize: quoteFontSize,
                height: 1.32,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.45,
                color: AppTheme.primaryColor1,
              ),
            ),
            const Spacer(),
            Row(
              children: [
                Text(
                  'bloomee.',
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.35,
                    color: style == LyricCardStyle.vibrantGlow
                        ? Colors.white.withValues(alpha: 0.90)
                        : palette.accent,
                  ),
                ),
                const Spacer(),
                Text(
                  'LYRICS',
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: Colors.white.withValues(alpha: 0.56),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

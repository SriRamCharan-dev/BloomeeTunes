import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/services/player/source_audio_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Compact Afterglow Liquid Glass pill showing live pre-mixer codec, bitrate,
/// and sample rate directly from libmpv. Renders nothing when unavailable so
/// Now Playing and Up Next stay spotless.
class SourceQualityBadge extends StatelessWidget {
  final EdgeInsetsGeometry padding;
  final bool compact;

  const SourceQualityBadge({
    super.key,
    this.padding = EdgeInsets.zero,
    this.compact = false,
  });

  Future<void> _showDetails(BuildContext context, SourceAudioInfo info) async {
    final engine = context.read<BloomeePlayerCubit>().bloomeePlayer.engine;
    SourceAudioInfo current = info;
    try {
      current = (await engine.refreshSourceInfo()) ?? info;
    } catch (_) {}
    final output = await engine.outputInfo();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF191520),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
        title: Row(
          children: [
            Icon(
              current.isLossless
                  ? Icons.graphic_eq_rounded
                  : Icons.audiotrack_rounded,
              size: 20,
              color: current.isLossless
                  ? AppTheme.accentColor1
                  : AppTheme.primaryColor2,
            ),
            const SizedBox(width: 8),
            const Flexible(
              child: Text(
                'Audio Signal',
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryColor1,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(
            'Source (pre-mixer)\n${current.detailSummary}\n\nPost-mixer output\n$output',
            style: const TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 13.5,
              height: 1.45,
              color: AppTheme.primaryColor2,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = context.read<BloomeePlayerCubit>().bloomeePlayer.engine;
    return StreamBuilder<SourceAudioInfo?>(
      stream: engine.sourceInfoStream,
      initialData: engine.sourceInfo,
      builder: (context, snapshot) {
        final info = snapshot.data;
        if (info == null) return const SizedBox.shrink();

        final highlight = info.isLossless;
        final textColor =
            highlight ? AppTheme.accentColor1 : AppTheme.primaryColor2;
        final icon = info.isHiRes
            ? Icons.high_quality_rounded
            : info.isLossless
                ? Icons.graphic_eq_rounded
                : Icons.audiotrack_rounded;

        return Padding(
          padding: padding,
          child: AfterglowPressSurface(
            borderRadius: BorderRadius.circular(999),
            pressScale: 0.96,
            onTap: () => _showDetails(context, info),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 10,
                vertical: compact ? 3 : 4,
              ),
              decoration: AppTheme.glassPill(radius: 999, active: highlight),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: compact ? 11 : 12.5,
                    color: textColor,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      info.compactBadge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: compact ? 10.5 : 11.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.1,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: textColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

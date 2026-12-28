import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:flutter/material.dart';

/// Pure Afterglow dynamic ambient field behind the Now Playing & Lyrics views.
/// Renders the exact vibrant `(glow, spill)` elliptical radial gradient field
/// extracted from the track artwork — zero muddy dark veil.
class ArtworkAmbientBackground extends StatelessWidget {
  final String imageUrl;
  final String? fallbackUrl;

  const ArtworkAmbientBackground({
    super.key,
    required this.imageUrl,
    this.fallbackUrl,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: AmbientField(
            imageUrl: imageUrl,
            fallbackUrl: fallbackUrl,
          ),
        ),
      ),
    );
  }
}

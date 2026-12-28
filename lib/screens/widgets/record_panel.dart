import 'package:flutter/material.dart';

/// Afterglow translucent obsidian-glass sheet surface for the mobile album panel.
/// Kept translucent so the full-luminosity [AmbientField] illuminates the header
/// and flows seamlessly through every track row underneath.
const recordPanel = BoxDecoration(
  borderRadius: BorderRadius.vertical(top: Radius.circular(34)),
  border: Border(
    top: BorderSide(color: Color(0x36FFFFFF), width: 1),
  ),
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x42140F1B),
      Color(0x2E0B090E),
    ],
  ),
);

const silverDisc = BoxDecoration(
  shape: BoxShape.circle,
  border: Border.fromBorderSide(
    BorderSide(color: Color(0x45FFFFFF), width: 1),
  ),
  gradient: LinearGradient(
    begin: Alignment(-0.4, -1.0),
    end: Alignment(0.4, 1.0),
    colors: [
      Color(0x3DFFFFFF),
      Color(0x16FFFFFF),
      Color(0x28FFFFFF),
    ],
    stops: [0.0, 0.62, 1.0],
  ),
  boxShadow: [
    BoxShadow(color: Color(0x38000000), blurRadius: 16, offset: Offset(0, 6)),
  ],
);

class RecordHandle extends StatelessWidget {
  const RecordHandle({super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 36,
          height: 4,
          margin: const EdgeInsets.only(top: 12, bottom: 16),
          decoration: BoxDecoration(
            color: const Color(0x66FFFFFF),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      );
}

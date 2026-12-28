import 'package:flutter/material.dart';

const recordPanel = BoxDecoration(
  borderRadius: BorderRadius.vertical(top: Radius.circular(38)),
  gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xff252528), Color(0xff515155)]),
  boxShadow: [
    BoxShadow(color: Colors.black26, offset: Offset(0, -6), blurRadius: 24)
  ],
);

const silverDisc = BoxDecoration(
  shape: BoxShape.circle,
  gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Colors.white, Color(0xffebebed), Color(0xffb1b1b6)]),
  boxShadow: [
    BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 5))
  ],
);

class RecordHandle extends StatelessWidget {
  const RecordHandle({super.key});
  @override
  Widget build(BuildContext context) => Center(
      child: Container(
          width: 39,
          height: 4,
          margin: const EdgeInsets.only(top: 11, bottom: 15),
          decoration: BoxDecoration(
              color: Colors.white38, borderRadius: BorderRadius.circular(3))));
}

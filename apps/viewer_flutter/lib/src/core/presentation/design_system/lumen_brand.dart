import 'package:flutter/material.dart';

abstract final class LumenBrand {
  static const name = 'Lumen';
  static const wordmark = 'LUMEN';
  static const displayFamily = 'ShipporiMincho';
  static const display = TextStyle(
    fontFamily: displayFamily,
    fontWeight: FontWeight.w600,
    height: 1.15,
  );
  static const wordmarkStyle = TextStyle(
    fontFamily: displayFamily,
    fontWeight: FontWeight.w700,
    fontSize: 30,
    height: 1.2,
    letterSpacing: 5.5,
  );
}

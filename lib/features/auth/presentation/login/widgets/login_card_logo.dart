import 'package:ezy_cable_digi/features/auth/presentation/login/widgets/login_palette.dart';
import 'package:flutter/material.dart';

/// Logo at the top of the login card, sized per flavor so each logo is
/// fully readable.
class LoginCardLogo extends StatelessWidget {
  const LoginCardLogo({
    super.key,
    required this.isMagik,
    required this.palette,
  });

  final bool isMagik;
  final LoginPalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;

    if (isMagik) {
      // Square artwork → small soft raised icon with a white rim.
      return Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: p.softDark,
              offset: const Offset(4, 6),
              blurRadius: 14,
            ),
            BoxShadow(
              color: p.softLight,
              offset: const Offset(-4, -4),
              blurRadius: 10,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(17),
          child: Image.asset(
            'assets/mainlogo_hd.jpg',
            width: 68,
            height: 68,
            fit: BoxFit.cover,
          ),
        ),
      );
    }

    // Ezy: the wide word-mark sits in the middle of a square, transparent
    // PNG. Showing only that band keeps "EZY CABLEDIGI" readable.
    return ClipRect(
      child: Image.asset(
        'assets/ezy_digi_pics.png',
        width: 140,
        height: 64,
        fit: BoxFit.cover,
      ),
    );
  }
}

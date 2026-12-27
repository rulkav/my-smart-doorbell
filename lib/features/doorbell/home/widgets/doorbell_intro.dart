import 'package:flutter/material.dart';

class DoorbellIntro extends StatelessWidget {
  const DoorbellIntro({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Direct P2P capture', style: TextStyle(fontSize: 22)),
      SizedBox(height: 8),
      Text(
        'Sign in to load cameras linked to your Aiwit account. The P2P client ID is generated per device.',
      ),
    ],
  );
}

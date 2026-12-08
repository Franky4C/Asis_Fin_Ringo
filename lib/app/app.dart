import 'package:flutter/material.dart';
import '../features/detector/presentation/detector_screen.dart';

class RingoFinAssApp extends StatelessWidget {
  const RingoFinAssApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Asistente Financiero Visual',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF145DA0),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF101820),
      ),
      home: const DetectorScreen(),
    );
  }
}

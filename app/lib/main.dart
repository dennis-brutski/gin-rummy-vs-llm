import 'package:material_ui/material_ui.dart';

import 'src/ui/theme.dart';

void main() {
  runApp(const GinApp());
}

/// The app. Home is a placeholder until the Home screen lands.
class GinApp extends StatelessWidget {
  const GinApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gin vs LLM',
      theme: buildTheme(),
      themeMode: ThemeMode.dark,
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) => Text(
              'Gin vs LLM',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
        ),
      ),
    );
  }
}

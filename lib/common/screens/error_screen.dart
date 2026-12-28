import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class ErrorScreen extends StatelessWidget {
  final Exception? error;

  const ErrorScreen(this.error, {super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/'),
        ),
      ),
      body: Column(
        children: [Expanded(child: Center(child: Text('$error')))],
      ),
    );
  }
}

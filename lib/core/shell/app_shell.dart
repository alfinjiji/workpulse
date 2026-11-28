import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'sidebar.dart';
import 'title_bar.dart';

/// Title bar on top, sidebar on the left, the current screen on the right.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          TitleBar(location: location),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Sidebar(location: location),
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

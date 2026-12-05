import 'package:flutter/material.dart';

/// Bottom sheet موحد للفورمات السريعة، مع مراعاة لوحة المفاتيح واتجاه RTL والثيم.
Future<void> showQuickFormSheet({
  required BuildContext context,
  required String title,
  required IconData icon,
  required Widget child,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (sheetContext) {
      final media = MediaQuery.of(sheetContext);
      return AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: (media.size.height * .88 - media.viewInsets.bottom)
            .clamp(media.size.height * .45, media.size.height * .88)
            .toDouble(),
        child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: Row(
                  children: [
                    Icon(icon, color: Theme.of(sheetContext).colorScheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'إغلاق',
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: child),
            ],
          ),
      );
    },
  );
}

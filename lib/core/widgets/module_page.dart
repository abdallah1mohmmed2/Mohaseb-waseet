import 'package:flutter/material.dart';

class ModulePage extends StatefulWidget {
  const ModulePage(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.icon,
      required this.primaryLabel,
      required this.items,
      this.onPrimary});
  final String title;
  final String subtitle;
  final IconData icon;
  final String primaryLabel;
  final List<ModuleItem> items;
  final VoidCallback? onPrimary;
  @override
  State<ModulePage> createState() => _ModulePageState();
}

class _ModulePageState extends State<ModulePage> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final normalized = query.trim().toLowerCase();
    final filtered = widget.items
        .where((item) =>
            normalized.isEmpty ||
            item.title.toLowerCase().contains(normalized) ||
            item.subtitle.toLowerCase().contains(normalized) ||
            item.trailing.toLowerCase().contains(normalized))
        .toList();
    final List<Widget> resultWidgets = filtered.isEmpty
        ? <Widget>[
            const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: Text('لا توجد بيانات مطابقة')))
          ]
        : filtered
            .map<Widget>((item) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(child: Icon(item.icon)),
                    title: Text(item.title,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(item.subtitle),
                    trailing: Text(item.trailing,
                        style: TextStyle(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w800)),
                    onTap: item.onTap,
                  ),
                ))
            .toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: widget.onPrimary,
          icon: const Icon(Icons.add),
          label: Text(widget.primaryLabel)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  CircleAvatar(
                      radius: 28,
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Icon(widget.icon,
                          color: theme.colorScheme.primary, size: 28)),
                  const SizedBox(width: 14),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(widget.subtitle,
                            style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 4),
                        Text('${filtered.length} سجلات',
                            style: theme.textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800))
                      ])),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
              onChanged: (value) => setState(() => query = value),
              decoration: InputDecoration(
                  hintText: 'بحث في ${widget.title}',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () => setState(() => query = ''),
                          icon: const Icon(Icons.clear)))),
          const SizedBox(height: 16),
          ...resultWidgets,
        ],
      ),
    );
  }
}

class ModuleItem {
  const ModuleItem(
      {required this.title,
      required this.subtitle,
      required this.trailing,
      this.icon = Icons.circle_outlined,
      this.onTap});
  final String title;
  final String subtitle;
  final String trailing;
  final IconData icon;
  final VoidCallback? onTap;
}

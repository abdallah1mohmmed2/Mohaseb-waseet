import 'package:flutter/material.dart';

/// حقل بحث موحد للحسابات والصناديق والمصروفات والأطراف.
class AccountSearchField extends StatefulWidget {
  const AccountSearchField({
    super.key,
    required this.label,
    required this.options,
    required this.selectedKey,
    required this.onSelected,
    this.onTextChanged,
  });

  final String label;
  final List<Map<String, String>> options;
  final String? selectedKey;
  final ValueChanged<String?> onSelected;
  final ValueChanged<String>? onTextChanged;

  @override
  State<AccountSearchField> createState() => AccountSearchFieldState();
}

class AccountSearchFieldState extends State<AccountSearchField> {
  late final TextEditingController controller;
  late final FocusNode focusNode;

  Map<String, String>? get selected => widget.options
      .where((item) => item['key'] == widget.selectedKey)
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(text: selected?['name'] ?? '');
    controller.addListener(_handleTextChanged);
    focusNode = FocusNode();
  }

  void _handleTextChanged() {
    widget.onTextChanged?.call(controller.text);
    final selectedName = selected?['name'];
    if (widget.selectedKey != null && selectedName != controller.text) {
      widget.onSelected(null);
    }
  }

  @override
  void didUpdateWidget(covariant AccountSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedKey != widget.selectedKey &&
        widget.selectedKey != null) {
      controller.text = selected?['name'] ?? '';
    }
  }

  void clearText() {
    controller.value = const TextEditingValue(
      text: '',
      selection: TextSelection.collapsed(offset: 0),
    );
    if (mounted) setState(() {});
  }

  void refreshTextForSelection() {
    controller.text = selected?['name'] ?? '';
  }

  void requestFocus() {
    if (mounted) focusNode.requestFocus();
  }

  @override
  void dispose() {
    controller.removeListener(_handleTextChanged);
    controller.dispose();
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<Map<String, String>>(
        textEditingController: controller,
        focusNode: focusNode,
        displayStringForOption: (item) => item['name'] ?? '',
        optionsBuilder: (value) {
          final query = value.text.trim().toLowerCase();
          if (query.isEmpty) return const Iterable<Map<String, String>>.empty();
          return widget.options.where((item) {
            final name = (item['name'] ?? '').toLowerCase();
            final key = (item['key'] ?? '').toLowerCase();
            final type = (item['type'] ?? '').toLowerCase();
            return name.contains(query) ||
                key.contains(query) ||
                type.contains(query);
          }).take(10);
        },
        onSelected: (item) {
          controller.text = item['name'] ?? '';
          widget.onSelected(item['key']);
        },
        fieldViewBuilder:
            (context, textController, fieldFocusNode, onFieldSubmitted) =>
                TextField(
          controller: textController,
          focusNode: fieldFocusNode,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: widget.label,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(
              tooltip: 'مسح',
              onPressed: () {
                textController.clear();
                widget.onSelected(null);
              },
              icon: const Icon(Icons.clear),
            ),
          ),
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: AlignmentDirectional.topStart,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260, minWidth: 300),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final item = options.elementAt(index);
                  final type = item['type'] ?? '';
                  return ListTile(
                    leading: Icon(_iconForType(type)),
                    title: Text(item['name'] ?? ''),
                    subtitle: Text(_typeLabel(type)),
                    onTap: () => onSelected(item),
                  );
                },
              ),
            ),
          ),
        ),
      );

  IconData _iconForType(String type) {
    if (type == 'cash') return Icons.account_balance_wallet_outlined;
    if (type == 'expense') return Icons.receipt_long_outlined;
    if (type == 'party') return Icons.person_outline;
    return Icons.account_balance_outlined;
  }

  String _typeLabel(String type) {
    switch (type) {
      case 'cash':
        return 'صندوق';
      case 'expense':
        return 'مصروف';
      case 'party':
        return 'حساب / طرف';
      case 'system':
        return 'حساب عام';
      default:
        return type;
    }
  }
}

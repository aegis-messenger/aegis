import 'l10n.dart';

import 'package:material_ui/material_ui.dart';

class InputField {
  final String label, initial, hint;
  final int lines;
  final bool secret;
  const InputField(
    this.label, {
    this.initial = '',
    this.hint = '',
    this.lines = 1,
    this.secret = false,
  });
}

class InputPage extends StatefulWidget {
  final String title, submit;
  final List<InputField> fields;
  const InputPage(this.title, this.fields, {super.key, this.submit = 'Done'});
  @override
  State<InputPage> createState() => _InputPageState();
}

class _InputPageState extends State<InputPage> {
  late final values = [for (final field in widget.fields) field.initial];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              for (final (i, field) in widget.fields.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: TextFormField(
                    initialValue: field.initial,
                    autofocus: i == 0,
                    maxLines: field.lines,
                    enableSuggestions: !field.secret,
                    autocorrect: !field.secret,
                    onChanged: (v) => values[i] = v,
                    decoration: InputDecoration(
                      labelText: field.label,
                      helperText: field.hint.isEmpty ? null : field.hint,
                      helperMaxLines: 4,
                    ),
                  ),
                ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.tr('Cancel')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(
                      context,
                      values.map((v) => v.trim()).toList(),
                    ),
                    child: Text(context.tr(widget.submit)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class DetailPage extends StatelessWidget {
  final Widget title, content;
  final List<Widget> actions;
  const DetailPage({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: title),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              content,
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

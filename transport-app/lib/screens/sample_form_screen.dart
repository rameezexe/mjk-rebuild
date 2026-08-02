import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'sample_detail_screen.dart';
import 'sites_screen.dart';

/// "Add sample details" — everything captured after scanning a new QR code.
class SampleFormScreen extends StatefulWidget {
  const SampleFormScreen({super.key, required this.qrCode});
  final String qrCode;

  @override
  State<SampleFormScreen> createState() => _SampleFormScreenState();
}

class _SampleFormScreenState extends State<SampleFormScreen> {
  final _form = GlobalKey<FormState>();
  final _nikshayId = TextEditingController();
  final _patientName = TextEditingController();

  Site? _point;
  Site? _lab;
  String _patientType = 'PRIVATE';
  String _testFor = 'DIAGNOSIS';
  int _sampleCount = 1;
  NamedOption? _specimen;
  NamedOption? _testType;

  List<NamedOption> _specimens = [];
  List<NamedOption> _testTypes = [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadOptions();
  }

  @override
  void dispose() {
    _nikshayId.dispose();
    _patientName.dispose();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    try {
      final api = context.read<ApiClient>();
      final specimens = await api.get('/transport/specimens') as List;
      final tests = await api.get('/transport/test-types') as List;
      if (!mounted) return;
      setState(() {
        _specimens = specimens
            .map((e) => NamedOption.fromJson(e as Map<String, dynamic>))
            .toList();
        _testTypes = tests
            .map((e) => NamedOption.fromJson(e as Map<String, dynamic>))
            .toList();
      });
    } on ApiException {
      // Dropdowns are optional; the sample can still be recorded without them.
    }
  }

  Future<void> _pickSite({required bool lab}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SitesScreen(
          labsOnly: lab,
          onPick: (site) => setState(() {
            if (lab) {
              _lab = site;
            } else {
              _point = site;
            }
          }),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_point == null) {
      setState(() => _error = 'Choose the collection point.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = context.read<ApiClient>();
      final json = await api.post('/transport/samples', body: {
        'qrCode': widget.qrCode,
        'collectionPointId': _point!.hfid,
        if (_lab != null) 'labId': _lab!.hfid,
        if (_nikshayId.text.trim().isNotEmpty)
          'nikshayId': _nikshayId.text.trim(),
        if (_patientName.text.trim().isNotEmpty)
          'patientName': _patientName.text.trim(),
        'patientType': _patientType,
        'testFor': _testFor,
        'sampleCount': _sampleCount,
        if (_specimen != null) 'specimenId': _specimen!.id,
        if (_testType != null) 'testTypeId': _testType!.id,
      }) as Map<String, dynamic>;

      if (!mounted) return;
      final sample = Sample.fromJson(json);
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => SampleDetailScreen(sampleId: sample.id),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sample details')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Save and start run'),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.qr_code_2, color: AppColors.accent),
                title: Text(widget.qrCode,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontFamily: 'monospace')),
                subtitle: const Text('Scanned code',
                    style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(height: 20),

            const SectionHeader('Where'),
            _SitePicker(
              label: 'Collection point',
              site: _point,
              onTap: () => _pickSite(lab: false),
            ),
            const SizedBox(height: 10),
            _SitePicker(
              label: 'Destination lab',
              site: _lab,
              optional: true,
              onTap: () => _pickSite(lab: true),
            ),

            const SizedBox(height: 22),
            const SectionHeader('Patient'),
            TextFormField(
              controller: _nikshayId,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Nikshay ID',
                helperText: 'Optional. Links this sample to the patient record.',
                helperMaxLines: 2,
              ),
              validator: (v) {
                final value = v?.trim() ?? '';
                if (value.isEmpty) return null;
                return RegExp(r'^\d{6,12}$').hasMatch(value)
                    ? null
                    : 'Must be 6-12 digits';
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _patientName,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Patient name'),
            ),

            const SizedBox(height: 18),
            _Choice(
              label: 'Type of patient',
              value: _patientType,
              options: const {'PRIVATE': 'Private', 'PUBLIC': 'Public'},
              onChanged: (v) => setState(() => _patientType = v),
            ),
            const SizedBox(height: 14),
            _Choice(
              label: 'Test for',
              value: _testFor,
              options: const {
                'DIAGNOSIS': 'Diagnosis',
                'TREATMENT': 'Treatment',
              },
              onChanged: (v) => setState(() => _testFor = v),
            ),

            const SizedBox(height: 22),
            const SectionHeader('Sample'),
            Row(
              children: [
                const Text('Number of samples',
                    style: TextStyle(color: AppColors.inkSoft, fontSize: 14)),
                const Spacer(),
                IconButton(
                  onPressed: _sampleCount > 1
                      ? () => setState(() => _sampleCount--)
                      : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text('$_sampleCount',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600)),
                IconButton(
                  onPressed: _sampleCount < 20
                      ? () => setState(() => _sampleCount++)
                      : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<NamedOption>(
              initialValue: _specimen,
              decoration: const InputDecoration(labelText: 'Specimen'),
              items: _specimens
                  .map((s) => DropdownMenuItem(value: s, child: Text(s.name)))
                  .toList(),
              onChanged: (v) => setState(() => _specimen = v),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<NamedOption>(
              initialValue: _testType,
              decoration: const InputDecoration(labelText: 'Type of test'),
              items: _testTypes
                  .map((t) => DropdownMenuItem(value: t, child: Text(t.name)))
                  .toList(),
              onChanged: (v) => setState(() => _testType = v),
            ),

            if (_error != null) ...[
              const SizedBox(height: 16),
              ErrorNote(_error!),
            ],
          ],
        ),
      ),
    );
  }
}

class _SitePicker extends StatelessWidget {
  const _SitePicker({
    required this.label,
    required this.site,
    required this.onTap,
    this.optional = false,
  });

  final String label;
  final Site? site;
  final VoidCallback onTap;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: Icon(
          site == null ? Icons.add_location_alt_outlined : Icons.place,
          color: site == null ? AppColors.inkFaint : AppColors.accent,
        ),
        title: Text(
          site?.name ?? label,
          style: TextStyle(
            fontWeight: site == null ? FontWeight.normal : FontWeight.w600,
            color: site == null ? AppColors.inkSoft : AppColors.ink,
            fontSize: 15,
          ),
        ),
        subtitle: Text(
          site == null
              ? (optional ? 'Optional — tap to choose' : 'Tap to choose')
              : [site!.district, 'HFID ${site!.hfid}']
                  .where((v) => v != null && v.toString().isNotEmpty)
                  .join(' · '),
          style: const TextStyle(fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right, color: AppColors.inkFaint),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(color: AppColors.inkSoft, fontSize: 13)),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: options.entries
              .map((e) => ButtonSegment(value: e.key, label: Text(e.value)))
              .toList(),
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
          style: SegmentedButton.styleFrom(
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.inkSoft,
            selectedBackgroundColor: AppColors.accentSoft,
            selectedForegroundColor: AppColors.accent,
            side: const BorderSide(color: AppColors.line),
          ),
        ),
      ],
    );
  }
}

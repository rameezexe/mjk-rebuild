import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class PatientDetailScreen extends StatefulWidget {
  const PatientDetailScreen({super.key, required this.nikshayId});

  final String nikshayId;

  @override
  State<PatientDetailScreen> createState() => _PatientDetailScreenState();
}

class _PatientDetailScreenState extends State<PatientDetailScreen> {
  PatientDetail? _patient;
  bool _loading = true;
  String? _error;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final api = context.read<ApiClient>();
      final json =
          await api.get('/patients/${widget.nikshayId}') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _patient = PatientDetail.fromJson(json);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// Camera or gallery → crop → upload. Cropping matters because field photos of
  /// paper forms are usually shot at an angle with a lot of desk in frame.
  Future<void> _addDocument() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined,
                  color: AppColors.accent),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading:
                  const Icon(Icons.photo_library_outlined, color: AppColors.accent),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    final picked = await ImagePicker().pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 2000,
    );
    if (picked == null || !mounted) return;

    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Crop document',
          toolbarColor: AppColors.accent,
          toolbarWidgetColor: Colors.white,
          lockAspectRatio: false,
        ),
        IOSUiSettings(title: 'Crop document'),
      ],
    );
    if (cropped == null || !mounted) return;

    final typeId = await _pickDocumentType();
    if (!mounted) return;

    setState(() => _uploading = true);
    try {
      final api = context.read<ApiClient>();
      await api.upload(
        '/patients/${widget.nikshayId}/documents',
        files: [File(cropped.path)],
        fields: {if (typeId != null) 'typeId': '$typeId'},
      );
      if (!mounted) return;
      await showMessage(context, 'Document uploaded');
      await _load();
    } on ApiException catch (e) {
      if (mounted) await showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<int?> _pickDocumentType() async {
    List<DocumentType> types = [];
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/document-types') as List;
      types = json
          .map((t) => DocumentType.fromJson(t as Map<String, dynamic>))
          .toList();
    } on ApiException {
      return null; // Type is optional — don't block the upload on this.
    }
    if (!mounted || types.isEmpty) return null;

    return showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'What kind of document is this?',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
              ),
            ),
            ...types.map(
              (t) => ListTile(
                title: Text(t.name),
                onTap: () => Navigator.pop(context, t.id),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Skip'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _patient;

    return Scaffold(
      appBar: AppBar(
        title: Text(p?.name ?? 'Patient'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(20),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                '#${widget.nikshayId}'
                '${p?.district != null ? " · ${p!.district}" : ""}',
                style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: p == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _uploading ? null : _addDocument,
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              icon: _uploading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.add_a_photo_outlined),
              label: Text(_uploading ? 'Uploading…' : 'Add document'),
            ),
      body: _buildBody(p),
    );
  }

  Widget _buildBody(PatientDetail? p) {
    if (_loading) {
      return const Center(
          child: CircularProgressIndicator(color: AppColors.accent));
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: ErrorNote(_error!, onRetry: _load),
      );
    }
    if (p == null) return const SizedBox.shrink();

    final dateFmt = DateFormat('d MMM yyyy');

    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (p.status != null)
                StatusPill(p.status!,
                    tone: p.status!.toLowerCase() == 'missing'
                        ? ChipTone.danger
                        : ChipTone.ok),
              if (p.patientStatus != null)
                StatusPill(p.patientStatus!.replaceAll('_', ' ').toLowerCase()),
            ],
          ),
          const SizedBox(height: 22),

          const SectionHeader('Details'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  _row('Phone', p.phone, isPhone: true),
                  const Divider(height: 18),
                  _row(
                    'Diagnosis date',
                    p.diagnosisDate == null
                        ? null
                        : dateFmt.format(p.diagnosisDate!),
                  ),
                  const Divider(height: 18),
                  _row('Current facility', p.facilityPhi),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),

          const SectionHeader('Follow-up status'),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(
                children: [
                  for (final f in p.followUps)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              f.label,
                              style: const TextStyle(
                                  color: AppColors.inkSoft, fontSize: 14),
                            ),
                          ),
                          FollowUpChip(f.value),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),

          SectionHeader('Documents (${p.documents.length})'),
          if (p.documents.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 26),
                child: Column(
                  children: const [
                    Icon(Icons.folder_open_outlined,
                        color: AppColors.inkFaint, size: 28),
                    SizedBox(height: 8),
                    Text('No documents yet',
                        style: TextStyle(color: AppColors.inkSoft)),
                  ],
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: p.documents.length,
              itemBuilder: (context, i) =>
                  _DocumentTile(document: p.documents[i]),
            ),

          if (p.visits.isNotEmpty) ...[
            const SizedBox(height: 22),
            SectionHeader('Visits (${p.visits.length})'),
            ...p.visits.map(
              (v) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    title: Text(v.doctorName ?? 'Visit'),
                    subtitle: Text(
                      '${v.facilityName ?? "No facility"} · '
                      '${dateFmt.format(v.visitedAt)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(String label, String? value, {bool isPhone = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: const TextStyle(color: AppColors.inkFaint, fontSize: 13),
          ),
        ),
        Expanded(
          child: Text(
            value ?? '—',
            style: TextStyle(
              color: value == null ? AppColors.inkFaint : AppColors.ink,
              fontSize: 14,
              fontWeight: isPhone ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
      ],
    );
  }
}

/// Thumbnails need a signed URL each; non-images get a typed tile instead.
class _DocumentTile extends StatefulWidget {
  const _DocumentTile({required this.document});

  final PatientDocument document;

  @override
  State<_DocumentTile> createState() => _DocumentTileState();
}

class _DocumentTileState extends State<_DocumentTile> {
  String? _url;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.document.isImage) _fetchUrl();
  }

  Future<void> _fetchUrl() async {
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/documents/${widget.document.id}/url')
          as Map<String, dynamic>;
      if (mounted) setState(() => _url = json['url'] as String);
    } on ApiException {
      if (mounted) setState(() => _failed = true);
    }
  }

  IconData get _icon => switch (widget.document.fileType) {
        'PDF' => Icons.picture_as_pdf_outlined,
        'AUDIO' => Icons.audiotrack_outlined,
        _ => Icons.insert_drive_file_outlined,
      };

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _openViewer(context),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.muted,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: widget.document.isImage && _url != null
            ? CachedNetworkImage(
                imageUrl: _url!,
                fit: BoxFit.cover,
                placeholder: (_, _) => const Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                errorWidget: (_, _, _) =>
                    const Icon(Icons.broken_image_outlined,
                        color: AppColors.inkFaint),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    widget.document.isImage && !_failed
                        ? Icons.hourglass_empty
                        : _icon,
                    color: AppColors.inkFaint,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.document.fileType,
                    style: const TextStyle(
                        fontSize: 10, color: AppColors.inkFaint),
                  ),
                ],
              ),
      ),
    );
  }

  void _openViewer(BuildContext context) {
    if (_url == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(widget.document.typeName ?? widget.document.fileType),
          ),
          body: Center(
            child: InteractiveViewer(
              maxScale: 5,
              child: CachedNetworkImage(imageUrl: _url!),
            ),
          ),
        ),
      ),
    );
  }
}

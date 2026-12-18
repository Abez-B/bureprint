import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/document/docx_converter.dart';
import '../../core/document/file_exporter_service.dart';
import '../../core/document/file_picker_service.dart';
import '../../core/document/office_document_converter.dart';
import '../../core/document/pdf_merge_service.dart';
import '../../core/document/universal_pdf_renderer.dart';
import '../../domain/models/imported_document.dart';
import 'document_provider.dart';
import 'document_thumbnail_view.dart';
import 'print_settings_modal.dart';

final filePickerServiceProvider = Provider<FilePickerService>((ref) {
  return const SystemFilePickerService();
});

class DocumentsScreen extends ConsumerWidget {
  const DocumentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docState = ref.watch(documentManagerProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isMultiSelecting = docState.isMultiSelecting;

    return Scaffold(
      appBar: isMultiSelecting
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel Selection',
                onPressed: () => ref
                    .read(documentManagerProvider.notifier)
                    .clearMultiSelection(),
              ),
              title: Text('${docState.selectedIds.length} Selected'),
              actions: [
                if (docState.selectedIds.length < docState.documents.length)
                  IconButton(
                    icon: const Icon(Icons.select_all_outlined),
                    tooltip: 'Select All',
                    onPressed: () =>
                        ref.read(documentManagerProvider.notifier).selectAll(),
                  ),
                if (docState.selectedIds.length >= 2)
                  IconButton(
                    icon: const Icon(Icons.merge_type_outlined),
                    tooltip: 'Merge Selected Files',
                    onPressed: () {
                      final selectedDocs = docState.documents
                          .where((d) => docState.selectedIds.contains(d.id))
                          .toList();
                      _mergeDocuments(context, ref, selectedDocs);
                    },
                  ),
              ],
            )
          : AppBar(
              title: const Text('Documents'),
              actions: [
                if (docState.documents.isNotEmpty)
                  IconButton(
                    tooltip: docState.viewMode == DocumentViewMode.grid
                        ? 'Switch to List View'
                        : 'Switch to Grid View',
                    icon: Icon(
                      docState.viewMode == DocumentViewMode.grid
                          ? Icons.view_list_outlined
                          : Icons.grid_view_outlined,
                    ),
                    onPressed: () => ref
                        .read(documentManagerProvider.notifier)
                        .toggleViewMode(),
                  ),
                PopupMenuButton<String>(
                  tooltip: 'Import',
                  icon: const Icon(Icons.add_circle_outline),
                  onSelected: (val) {
                    if (val == 'images') {
                      _pickFiles(context, ref, DocumentPickMode.images);
                    } else if (val == 'documents') {
                      _pickFiles(context, ref, DocumentPickMode.documents);
                    } else if (val == 'all') {
                      _pickFiles(context, ref, DocumentPickMode.allFiles);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'images',
                      child: Row(
                        children: [
                          Icon(Icons.photo_library_outlined, size: 20),
                          SizedBox(width: 10),
                          Text('Photos / Image'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'documents',
                      child: Row(
                        children: [
                          Icon(Icons.picture_as_pdf_outlined, size: 20),
                          SizedBox(width: 10),
                          Text('PDF Document'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'all',
                      child: Row(
                        children: [
                          Icon(Icons.folder_open_outlined, size: 20),
                          SizedBox(width: 10),
                          Text('All Files'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
      body: docState.documents.isEmpty
          ? Center(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.description_outlined,
                        size: 56,
                        color: isDark
                            ? const Color(0xFF757575)
                            : const Color(0xFF9E9E9E),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'No documents yet',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Import documents or photos to preview and print without cloud processing.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark
                              ? const Color(0xFF9E9E9E)
                              : const Color(0xFF757575),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.icon(
                            onPressed: () => _pickFiles(
                                context, ref, DocumentPickMode.images),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: const Text('Select Photos / Images'),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: () => _pickFiles(
                                context, ref, DocumentPickMode.documents),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Open PDF Document'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            )
          : docState.viewMode == DocumentViewMode.grid
              ? GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 0.68,
                  ),
                  itemCount: docState.documents.length,
                  itemBuilder: (context, index) {
                    final doc = docState.documents[index];
                    final isChecked = docState.selectedIds.contains(doc.id);
                    final isCurrentTarget =
                        docState.selectedDocument?.id == doc.id;

                    return Card(
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: isChecked
                              ? (isDark ? Colors.white : Colors.black)
                              : isCurrentTarget
                                  ? (isDark
                                      ? const Color(0xFF888888)
                                      : const Color(0xFF444444))
                                  : (isDark
                                      ? const Color(0xFF333333)
                                      : const Color(0xFFE0E0E0)),
                          width: isChecked || isCurrentTarget ? 2.0 : 1.0,
                        ),
                      ),
                      child: InkWell(
                        onLongPress: () {
                          // Long press triggers multi-selection mode for merging
                          ref
                              .read(documentManagerProvider.notifier)
                              .toggleSelection(doc.id);
                        },
                        onTap: () {
                          if (isMultiSelecting) {
                            ref
                                .read(documentManagerProvider.notifier)
                                .toggleSelection(doc.id);
                          } else {
                            ref
                                .read(documentManagerProvider.notifier)
                                .selectDocument(doc);
                            PrintSettingsModal.show(context, doc);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Visual Document Thumbnail (PDF or Image)
                              Expanded(
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: DocumentThumbnailView(
                                        document: doc,
                                        width: double.infinity,
                                        height: double.infinity,
                                      ),
                                    ),
                                    if (isMultiSelecting)
                                      Positioned(
                                        top: 6,
                                        right: 6,
                                        child: Container(
                                          padding: const EdgeInsets.all(2),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isChecked
                                                ? (isDark
                                                    ? Colors.white
                                                    : Colors.black)
                                                : (isDark
                                                    ? Colors.black87
                                                    : Colors.white70),
                                            border: Border.all(
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black,
                                              width: 1.5,
                                            ),
                                          ),
                                          child: Icon(
                                            isChecked
                                                ? Icons.check
                                                : Icons.circle_outlined,
                                            size: 16,
                                            color: isChecked
                                                ? (isDark
                                                    ? Colors.black
                                                    : Colors.white)
                                                : Colors.transparent,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              // Full-width clean document title
                              Semantics(
                                label: doc.name,
                                excludeSemantics: true,
                                child: Text(
                                  _formatDisplayFilename(doc.name),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                    height: 1.22,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(height: 6),
                              // Format badge + metadata + compact action menu row
                              Row(
                                children: [
                                  _DocumentFormatBadge(
                                    label: _documentTypeLabel(doc),
                                    isDark: isDark,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '${doc.formattedFileSize}${doc.pageCount != null ? " · ${doc.pageCount}p" : ""}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark
                                            ? const Color(0xFF9E9E9E)
                                            : const Color(0xFF757575),
                                      ),
                                    ),
                                  ),
                                  if (!isMultiSelecting)
                                    PopupMenuButton<String>(
                                      icon: Icon(
                                        Icons.more_vert,
                                        size: 18,
                                        color: isDark
                                            ? const Color(0xFFBDBDBD)
                                            : const Color(0xFF616161),
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        minimumSize: const Size(28, 28),
                                        padding: EdgeInsets.zero,
                                      ),
                                      onSelected: (val) {
                                        if (val == 'settings') {
                                          PrintSettingsModal.show(context, doc);
                                        } else if (val == 'download') {
                                          _downloadDocument(context, doc);
                                        } else if (val == 'select') {
                                          ref
                                              .read(documentManagerProvider
                                                  .notifier)
                                              .toggleSelection(doc.id);
                                        } else if (val == 'remove') {
                                          ref
                                              .read(documentManagerProvider
                                                  .notifier)
                                              .removeDocument(doc.id);
                                        }
                                      },
                                      itemBuilder: (ctx) => [
                                        const PopupMenuItem(
                                          value: 'settings',
                                          child: Text('Print Settings'),
                                        ),
                                        const PopupMenuItem(
                                          value: 'download',
                                          child: Text('Save / Download PDF'),
                                        ),
                                        const PopupMenuItem(
                                          value: 'select',
                                          child: Text('Select for Merge'),
                                        ),
                                        const PopupMenuItem(
                                          value: 'remove',
                                          child: Text('Remove'),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: docState.documents.length,
                  itemBuilder: (context, index) {
                    final doc = docState.documents[index];
                    final isChecked = docState.selectedIds.contains(doc.id);
                    final isCurrentTarget =
                        docState.selectedDocument?.id == doc.id;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: isChecked
                              ? (isDark ? Colors.white : Colors.black)
                              : isCurrentTarget
                                  ? (isDark
                                      ? const Color(0xFF888888)
                                      : const Color(0xFF444444))
                                  : (isDark
                                      ? const Color(0xFF333333)
                                      : const Color(0xFFE0E0E0)),
                          width: isChecked || isCurrentTarget ? 2.0 : 1.0,
                        ),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                        horizontalTitleGap: 12,
                        onLongPress: () {
                          ref
                              .read(documentManagerProvider.notifier)
                              .toggleSelection(doc.id);
                        },
                        selected: isChecked || isCurrentTarget,
                        onTap: () {
                          if (isMultiSelecting) {
                            ref
                                .read(documentManagerProvider.notifier)
                                .toggleSelection(doc.id);
                          } else {
                            ref
                                .read(documentManagerProvider.notifier)
                                .selectDocument(doc);
                            PrintSettingsModal.show(context, doc);
                          }
                        },
                        leading: isMultiSelecting
                            ? Checkbox(
                                value: isChecked,
                                onChanged: (_) {
                                  ref
                                      .read(documentManagerProvider.notifier)
                                      .toggleSelection(doc.id);
                                },
                              )
                            : SizedBox(
                                width: 44,
                                height: 52,
                                child: DocumentThumbnailView(
                                  document: doc,
                                  width: 44,
                                  height: 52,
                                ),
                              ),
                        title: Semantics(
                          label: doc.name,
                          excludeSemantics: true,
                          child: Text(
                            _formatDisplayFilename(doc.name),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                              height: 1.25,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: [
                              _DocumentFormatBadge(
                                label: _documentTypeLabel(doc),
                                isDark: isDark,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${doc.formattedFileSize}${doc.pageCount != null ? " · ${doc.pageCount} pages" : ""}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? const Color(0xFF9E9E9E)
                                        : const Color(0xFF757575),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        trailing: isMultiSelecting
                            ? null
                            : PopupMenuButton<String>(
                                icon: const Icon(Icons.more_vert, size: 20),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                onSelected: (val) {
                                  if (val == 'settings') {
                                    PrintSettingsModal.show(context, doc);
                                  } else if (val == 'download') {
                                    _downloadDocument(context, doc);
                                  } else if (val == 'remove') {
                                    ref
                                        .read(documentManagerProvider.notifier)
                                        .removeDocument(doc.id);
                                  } else if (val == 'select') {
                                    ref
                                        .read(documentManagerProvider.notifier)
                                        .toggleSelection(doc.id);
                                  }
                                },
                                itemBuilder: (ctx) => [
                                  const PopupMenuItem(
                                    value: 'settings',
                                    child: Row(
                                      children: [
                                        Icon(Icons.tune_outlined, size: 18),
                                        SizedBox(width: 8),
                                        Text('Print Settings'),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'download',
                                    child: Row(
                                      children: [
                                        Icon(Icons.download_outlined, size: 18),
                                        SizedBox(width: 8),
                                        Text('Save / Download PDF'),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'select',
                                    child: Row(
                                      children: [
                                        Icon(Icons.checklist, size: 18),
                                        SizedBox(width: 8),
                                        Text('Select for Merge'),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'remove',
                                    child: Row(
                                      children: [
                                        Icon(Icons.delete_outline, size: 18),
                                        SizedBox(width: 8),
                                        Text('Remove'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    );
                  },
                ),
    );
  }

  Future<void> _pickFiles(
    BuildContext context,
    WidgetRef ref,
    DocumentPickMode mode,
  ) async {
    final picker = ref.read(filePickerServiceProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    try {
      final picked = await picker.pickFiles(mode: mode, allowMultiple: true);
      if (picked.isEmpty) return;

      final validDocs = <ImportedDocument>[];
      final errors = <String>[];

      for (final doc in picked) {
        if (OfficeDocumentConverter.isConvertibleOfficeDocument(
              doc.filePath,
              doc.mimeType,
            ) &&
            await File(doc.filePath).exists()) {
          try {
            await OfficeDocumentConverter.instance
                .convertToPdfOrThrow(doc.filePath);
            final pageCount =
                await UniversalPdfRenderer.instance.getPageCount(doc.filePath);
            validDocs.add(doc.copyWith(pageCount: pageCount));
          } on DocxConversionException catch (e) {
            errors.add('${doc.name}: ${e.message}');
          } catch (e) {
            errors.add('${doc.name}: $e');
          }
        } else {
          validDocs.add(doc);
        }
      }

      for (final doc in validDocs) {
        ref.read(documentManagerProvider.notifier).addDocument(doc);
      }

      if (context.mounted) {
        final message = errors.isEmpty
            ? 'Imported ${validDocs.length} file(s) successfully'
            : validDocs.isEmpty
                ? 'Could not import ${errors.first}'
                : 'Imported ${validDocs.length} file(s); failed ${errors.first}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              message,
              style: TextStyle(color: isDark ? Colors.black : Colors.white),
            ),
            backgroundColor: isDark ? Colors.white : Colors.black,
            duration: Duration(seconds: errors.isEmpty ? 2 : 4),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to pick file: $e',
              style: TextStyle(color: isDark ? Colors.black : Colors.white),
            ),
            backgroundColor: isDark ? Colors.white : Colors.black,
          ),
        );
      }
    }
  }

  Future<void> _mergeDocuments(
    BuildContext context,
    WidgetRef ref,
    List<ImportedDocument> docs,
  ) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const mergeService = LocalPdfMergeService();

    try {
      final merged = await mergeService.mergeDocuments(docs);
      ref.read(documentManagerProvider.notifier).addDocument(merged);
      ref.read(documentManagerProvider.notifier).clearMultiSelection();

      if (context.mounted) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  Icons.auto_awesome,
                  size: 18,
                  color: isDark ? Colors.black : Colors.white,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Merged into ${merged.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDark ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: isDark ? Colors.white : const Color(0xFF1E1E1E),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            action: SnackBarAction(
              label: 'SAVE PDF',
              textColor: isDark ? Colors.black : Colors.white,
              onPressed: () => _downloadDocument(context, merged),
            ),
          ),
        );
        // Automatically open print settings for the freshly merged document!
        PrintSettingsModal.show(context, merged);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to merge files: $e',
              style: TextStyle(color: isDark ? Colors.black : Colors.white),
            ),
            backgroundColor: isDark ? Colors.white : Colors.black,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      }
    }
  }

  Future<void> _downloadDocument(
    BuildContext context,
    ImportedDocument doc,
  ) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const exporter = FileExporterService();

    try {
      final savedPath = await exporter.exportDocument(doc);
      if (savedPath != null && context.mounted) {
        final decodedName = Uri.decodeComponent(savedPath.split('/').last);
        final displayPath = savedPath.contains('/BurePrint/')
            ? 'BurePrint/$decodedName'
            : decodedName;

        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: isDark ? Colors.black : Colors.white,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Saved to $displayPath',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDark ? Colors.black : Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: isDark ? Colors.white : const Color(0xFF1E1E1E),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Failed to download document: $e',
              style: TextStyle(color: isDark ? Colors.black : Colors.white),
            ),
            backgroundColor: isDark ? Colors.white : Colors.black,
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      }
    }
  }

  /// Cleans underscores/hyphens with soft break points and removes the trailing
  /// extension since the type pill already shows it cleanly below.
  static String _formatDisplayFilename(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) return 'Untitled Document';
    final dotIndex = trimmed.lastIndexOf('.');
    final stem = (dotIndex > 0 && trimmed.length - dotIndex <= 6)
        ? trimmed.substring(0, dotIndex)
        : trimmed;
    return stem.replaceAll('_', '_\u200B').replaceAll('-', '-\u200B');
  }

  /// Short uppercase format label shown on each document card.
  static String _documentTypeLabel(ImportedDocument doc) {
    final dotIndex = doc.name.lastIndexOf('.');
    if (dotIndex > 0 && doc.name.length - dotIndex <= 6) {
      return doc.name.substring(dotIndex + 1).toUpperCase();
    }
    final mime = doc.mimeType.toLowerCase();
    if (mime == 'application/pdf') return 'PDF';
    if (mime.contains('wordprocessingml')) return 'DOCX';
    if (mime.startsWith('image/')) {
      return mime.split('/').last.toUpperCase();
    }
    return 'DOC';
  }
}

class _DocumentFormatBadge extends StatelessWidget {
  const _DocumentFormatBadge({
    required this.label,
    required this.isDark,
  });

  final String label;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2B2B2B) : const Color(0xFFEDEDED),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: isDark ? const Color(0xFFD0D0D0) : const Color(0xFF424242),
        ),
      ),
    );
  }
}

import '../../../shared/design/customer_colors.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../auth/models/customer_auth_models.dart';
import '../data/support_api.dart';
import '../models/support_models.dart';
import 'new_complaint_screen.dart';
import 'complaint_detail_screen.dart';

class ComplaintsListScreen extends StatefulWidget {
  const ComplaintsListScreen({
    super.key,
    required this.session,
    required this.supportApi,
  });

  final CustomerSession session;
  final SupportApi supportApi;

  @override
  State<ComplaintsListScreen> createState() => _ComplaintsListScreenState();
}

class _ComplaintsListScreenState extends State<ComplaintsListScreen> {
  List<Complaint> _complaints = [];
  bool _loading = true;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.supportApi.listMyComplaints(
        accessToken: widget.session.accessToken,
      );
      setState(() {
        _complaints = result;
        _loading = false;
      });
    } on ApiException catch (e) {
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openNew() async {
    final created = await Navigator.of(context).push<Complaint>(
      MaterialPageRoute(
        builder: (_) => NewComplaintScreen(
          session: widget.session,
          supportApi: widget.supportApi,
        ),
      ),
    );
    if (created != null) {
      setState(() => _complaints.insert(0, created));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: AppBar(
        backgroundColor: customerColor(
          context,
          CustomerFigmaColors.surface,
          role: CustomerColorRole.surface,
        ),
        elevation: 0,
        leading: FigmaBackButton(onPressed: () => Navigator.of(context).pop()),
        title: Text(
          'Support',
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: Icon(
              Icons.refresh_rounded,
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.foreground,
              ),
            ),
            onPressed: _load,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openNew,
        backgroundColor: customerColor(
          context,
          CustomerFigmaColors.primary,
          role: CustomerColorRole.surface,
        ),
        foregroundColor: customerColor(
          context,
          CustomerFigmaColors.text,
          role: CustomerColorRole.button,
        ),
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'New complaint',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(
                color: customerColor(
                  context,
                  CustomerFigmaColors.primary,
                  role: CustomerColorRole.surface,
                ),
              ),
            )
          : _error != null
          ? _ErrorView(error: _error!, onRetry: _load)
          : _complaints.isEmpty
          ? const _EmptyView()
          : RefreshIndicator(
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.surface,
              ),
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                itemCount: _complaints.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final c = _complaints[index];
                  return _ComplaintTile(
                    complaint: c,
                    onTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ComplaintDetailScreen(
                            complaint: c,
                            session: widget.session,
                            supportApi: widget.supportApi,
                          ),
                        ),
                      );
                      _load();
                    },
                  );
                },
              ),
            ),
    );
  }
}

class _ComplaintTile extends StatelessWidget {
  const _ComplaintTile({required this.complaint, required this.onTap});

  final Complaint complaint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              _StatusDot(status: complaint.status),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      complaint.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: customerColor(
                          context,
                          CustomerFigmaColors.text,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        _ServiceChip(serviceType: complaint.serviceType),
                        const SizedBox(width: 8),
                        Text(
                          _formatDate(complaint.createdAt),
                          style: TextStyle(
                            color: customerColor(
                              context,
                              CustomerFigmaColors.muted,
                              role: CustomerColorRole.foreground,
                            ),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _StatusBadge(
                label: complaint.statusLabel,
                status: complaint.status,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}';
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(status);
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: customerColor(context, color, role: CustomerColorRole.surface),
      ),
    );
  }

  Color _colorFor(String s) => switch (s) {
    'open' => const Color(0xFF8A5B00),
    'under_review' => const Color(0xFF2563EB),
    'resolved' || 'closed' => CustomerFigmaColors.primary,
    'escalated' => const Color(0xFFA81717),
    _ => CustomerFigmaColors.muted,
  };
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label, required this.status});
  final String label;
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          color.withValues(alpha: 0.1),
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: customerColor(
            context,
            color,
            role: CustomerColorRole.foreground,
          ),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Color _colorFor(String s) => switch (s) {
    'open' => const Color(0xFF8A5B00),
    'under_review' => const Color(0xFF2563EB),
    'resolved' || 'closed' => CustomerFigmaColors.primary,
    'escalated' => const Color(0xFFA81717),
    _ => CustomerFigmaColors.muted,
  };
}

class _ServiceChip extends StatelessWidget {
  const _ServiceChip({required this.serviceType});
  final String serviceType;

  @override
  Widget build(BuildContext context) {
    final label = switch (serviceType) {
      'taxi' => 'Taxi',
      'dispatch' => 'Dispatch',
      'hauling' => 'Hauling',
      _ => 'Platform',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          CustomerFigmaColors.primaryPale,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: customerColor(
            context,
            CustomerFigmaColors.darkGreen,
            role: CustomerColorRole.foreground,
          ),
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: customerColor(
                context,
                CustomerFigmaColors.primaryPale,
                role: CustomerColorRole.surface,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.support_agent_rounded,
              size: 38,
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'No complaints yet',
            style: TextStyle(
              color: customerColor(
                context,
                CustomerFigmaColors.text,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tap the button below to raise a support request.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: customerColor(
                context,
                CustomerFigmaColors.muted,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});
  final ApiException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: customerColor(
                context,
                Color(0xFFA81717),
                role: CustomerColorRole.foreground,
              ),
              size: 40,
            ),
            const SizedBox(height: 16),
            Text(
              error.message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.text,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 20),
            FigmaPrimaryButton(label: 'Try again', onPressed: onRetry),
          ],
        ),
      ),
    );
  }
}

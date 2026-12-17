import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum MotorControllerType { foc, acServo }

/// Keeps protocol selection outside the individual device sessions.
class ControllerSelectionPage extends StatefulWidget {
  const ControllerSelectionPage({super.key, required this.pageBuilder});

  final Widget Function(MotorControllerType type) pageBuilder;

  @override
  State<ControllerSelectionPage> createState() =>
      _ControllerSelectionPageState();
}

class _ControllerSelectionPageState extends State<ControllerSelectionPage> {
  MotorControllerType? _lastUsed;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _loadSelection();
  }

  Future<void> _loadSelection() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('motorControllerType');
    if (!mounted) return;
    setState(() {
      _lastUsed = MotorControllerType.values
          .where((type) => type.name == saved)
          .firstOrNull;
    });
  }

  Future<void> _open(MotorControllerType type) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('motorControllerType', type.name);
      if (!mounted) return;
      setState(() => _lastUsed = type);
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => widget.pageBuilder(type)));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('GMT Turntable')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Image.asset('icon/GMT.png', height: 72),
              ),
              const SizedBox(height: 32),
              Text('연결할 제어기를 선택하세요', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 12),
              Text(
                '제어기에 맞는 운전 화면과 설정을 불러옵니다.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 28),
              _controllerCard(
                type: MotorControllerType.foc,
                icon: Icons.album_outlined,
                title: '기존 FOC 제어기',
                subtitle: 'FOC_TURNTABLE',
                description: 'RPM 제어 · 속도 PID / 전류 PI · 속도 그래프',
              ),
              const SizedBox(height: 16),
              _controllerCard(
                type: MotorControllerType.acServo,
                icon: Icons.precision_manufacturing_outlined,
                title: 'AC서보 제어기',
                subtitle: 'BLE 2.2',
                description: '독립 운전 · 서보 상태 · 드라이브 설정 / RAM 원복',
              ),
              const SizedBox(height: 24),
              const Text('제어기를 변경하려면 운전 화면에서 뒤로 이동하세요.'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _controllerCard({
    required MotorControllerType type,
    required IconData icon,
    required String title,
    required String subtitle,
    required String description,
  }) {
    final recent = _lastUsed == type;
    return Card.outlined(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('controller-${type.name}'),
        onTap: _opening ? null : () => _open(type),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 36,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Text(subtitle),
                    const SizedBox(height: 12),
                    Text(description),
                    if (recent) ...[
                      const SizedBox(height: 12),
                      const Text(
                        '최근 사용',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

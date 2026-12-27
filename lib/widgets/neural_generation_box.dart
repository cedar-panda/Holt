import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../services/locale_strings.dart';
import '../theme/app_theme.dart';

class NeuralGenerationBox extends StatefulWidget {
  const NeuralGenerationBox({super.key});

  @override
  State<NeuralGenerationBox> createState() => _NeuralGenerationBoxState();
}

class _NeuralGenerationBoxState extends State<NeuralGenerationBox>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  final DateTime _startTime = DateTime.now();
  final ValueNotifier<Duration> _elapsed = ValueNotifier(Duration.zero);
  Timer? _elapsedTimer;
  bool _motionDisabled = false;
  late List<_Node> _nodes;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
    _startElapsedTimer();

    _nodes = List.generate(20, (index) {
      return _Node(
        offset: Offset(Random().nextDouble(), Random().nextDouble()),
        velocity: Offset(
          (Random().nextDouble() - 0.5) * 0.2,
          (Random().nextDouble() - 0.5) * 0.2,
        ),
      );
    });
  }

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _elapsed.value = DateTime.now().difference(_startTime);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (_motionDisabled == disabled) return;
    _motionDisabled = disabled;
    if (disabled) {
      _controller.stop();
      _elapsedTimer?.cancel();
    } else {
      _controller.repeat();
      _startElapsedTimer();
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _elapsed.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = YanciTheme.accent.withValues(alpha: 1);
    final accentLight = YanciTheme.accentLight.withValues(alpha: 1);
    final lineColor = YanciTheme.particleTone(accent, minContrast: 2.6);
    final nodeColor = YanciTheme.particleTone(accentLight, minContrast: 3.0);
    final panelStart = Color.alphaBlend(
      accent.withValues(alpha: YanciTheme.isDark ? 0.14 : 0.08),
      YanciTheme.surfacePanel,
    );
    final panelEnd = Color.alphaBlend(
      accentLight.withValues(alpha: YanciTheme.isDark ? 0.09 : 0.05),
      YanciTheme.surfacePanel,
    );

    return AspectRatio(
      aspectRatio: 1.0,
      child: Container(
        key: const ValueKey<String>('image-generation-surface'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[panelStart, panelEnd],
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: accent.withValues(alpha: YanciTheme.isDark ? 0.22 : 0.16),
            width: 0.75,
          ),
          boxShadow: [
            BoxShadow(
              color: YanciTheme.accentGlow.withValues(
                alpha: YanciTheme.isDark ? 0.18 : 0.11,
              ),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  return CustomPaint(
                    key: const ValueKey<String>(
                      'image-generation-neural-paint',
                    ),
                    painter: _NeuralNetworkPainter(
                      progress: _controller.value,
                      nodes: _nodes,
                      lineColor: lineColor,
                      nodeColor: nodeColor,
                    ),
                    size: Size.infinite,
                  );
                },
              ),
              Positioned(
                bottom: 12,
                right: 12,
                child: ValueListenableBuilder<Duration>(
                  valueListenable: _elapsed,
                  builder: (context, elapsed, _) {
                    final minutes = elapsed.inMinutes.toString().padLeft(
                      2,
                      '0',
                    );
                    final seconds = (elapsed.inSeconds % 60).toString().padLeft(
                      2,
                      '0',
                    );
                    final millis = (elapsed.inMilliseconds % 1000 ~/ 100)
                        .toString();
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Color.alphaBlend(
                          accent.withValues(alpha: 0.12),
                          panelEnd,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.18),
                          width: 0.5,
                        ),
                      ),
                      child: Text(
                        '$minutes:$seconds.$millis',
                        style: TextStyle(
                          color: YanciTheme.textSecondary,
                          fontSize: 12,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Center(
                child: Text(
                  L.pick(en: 'Generating…', zhTW: '生成中…'),
                  style: TextStyle(
                    color: YanciTheme.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Node {
  Offset offset;
  Offset velocity;

  _Node({required this.offset, required this.velocity});
}

class _NeuralNetworkPainter extends CustomPainter {
  final double progress;
  final List<_Node> nodes;
  final Color lineColor;
  final Color nodeColor;

  _NeuralNetworkPainter({
    required this.progress,
    required this.nodes,
    required this.lineColor,
    required this.nodeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = lineColor.withValues(alpha: 0.6)
      ..strokeWidth = 1.0;

    final nodePaint = Paint()
      ..color = nodeColor
      ..style = PaintingStyle.fill;

    // Update node positions based on velocity and bounce off edges
    for (var node in nodes) {
      node.offset += node.velocity * 0.05; // Adjust speed

      if (node.offset.dx < 0 || node.offset.dx > 1) {
        node.velocity = Offset(-node.velocity.dx, node.velocity.dy);
        node.offset = Offset(node.offset.dx.clamp(0.0, 1.0), node.offset.dy);
      }
      if (node.offset.dy < 0 || node.offset.dy > 1) {
        node.velocity = Offset(node.velocity.dx, -node.velocity.dy);
        node.offset = Offset(node.offset.dx, node.offset.dy.clamp(0.0, 1.0));
      }
    }

    final mappedNodes = nodes
        .map((n) => Offset(n.offset.dx * size.width, n.offset.dy * size.height))
        .toList();

    for (int i = 0; i < mappedNodes.length; i++) {
      for (int j = i + 1; j < mappedNodes.length; j++) {
        final dist = (mappedNodes[i] - mappedNodes[j]).distance;
        if (dist < 80) {
          paint.color = lineColor.withValues(alpha: (1 - dist / 80) * 0.5);
          canvas.drawLine(mappedNodes[i], mappedNodes[j], paint);
        }
      }
      canvas.drawCircle(mappedNodes[i], 2, nodePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _NeuralNetworkPainter old) => true;
}

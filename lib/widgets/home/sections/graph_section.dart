import 'package:flutter/material.dart';
import 'package:proyecto_imu_v1_3/sensor/data/sensor_processor.dart';
import 'package:proyecto_imu_v1_3/sensor/sensor_manager.dart';
import 'package:proyecto_imu_v1_3/widgets/graphbuilder.dart';
import '../../cards/graph_card.dart';
import '../../common/section_title.dart';

class GraphSection extends StatelessWidget {
  final DataProcessor dataProcessor;
  final SensorManager sensorManager;
  final List<int> availableWindows;
  final int? selectedWindowIndex;
  final Function(int?) onWindowSelected;
  final Animation<double> pulseAnimation;
  final GraphBuilder graphBuilder;

  const GraphSection({
    super.key,
    required this.dataProcessor,
    required this.sensorManager,
    required this.availableWindows,
    required this.selectedWindowIndex,
    required this.onWindowSelected,
    required this.pulseAnimation,
    required this.graphBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: () async {
                final path = await dataProcessor.exportRawAndFourthOrder();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('JSON guardado en: $path'),
                  ),
                );
              },
              icon: const Icon(Icons.save_alt, size: 18),
              label: const Text('Guardar JSON'),
              style: ElevatedButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.blueGrey.shade700,
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (sensorManager.isRunning) ...[
            const SizedBox(height: 16),
            _buildRecordingIndicator(),
          ] else ...[
            if (availableWindows.isNotEmpty) ...[
              _buildWindowSelector(),
              const SizedBox(height: 24),
            ],
            _buildGraphs(),
          ],
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _buildWindowSelector() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.white.withValues(alpha: 0.1),
            Colors.white.withValues(alpha: 0.05),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.2),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune, color: Colors.white, size: 20),
              const SizedBox(width: 8),
              const Text(
                'Seleccionar Ventana para AnÃ¡lisis',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.2),
                width: 1,
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: selectedWindowIndex,
                hint: Text(
                  'Elige una ventana para visualizar',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
                dropdownColor: const Color(0xFF1A1E3A),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                ),
                isExpanded: true,
                icon: Icon(
                  Icons.arrow_drop_down,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
                items: availableWindows.map((index) {
                  return DropdownMenuItem<int>(
                    value: index,
                    child: Text(
                      'Ventana ${index + 1} (${dataProcessor.pasosPorVentana.length > index ? "${dataProcessor.pasosPorVentana[index]} pasos" : "Sin datos"})',
                    ),
                  );
                }).toList(),
                onChanged: onWindowSelected,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGraphs() {
    return Column(
      children: [
        // SecciÃ³n de AcelerÃ³metro
        SectionTitle(
          title: 'Datos del AcelerÃ³metro',
          icon: Icons.speed,
          color: const Color(0xFF667eea),
        ),
        GraphCard(
          title: 'AcelerÃ³metro (SeÃ±al Original)',
          data: dataProcessor.accMagnitudeListDesfasada,
          color: const Color(0xFF667eea),
          graphBuilder: graphBuilder,
          peakThreshold: 1.2, // â­ umbralPicoSinFiltrar
          valleyThreshold: -0.6, // â­ umbralValleSinFiltrar
        ),
        
        // NUEVO: GrÃ¡fica para el filtro de 2do orden
        GraphCard(
          title: 'AcelerÃ³metro (Filtro 2do Orden)',
          data: dataProcessor.accMagnitudeListFiltered2ndOrder.sublist(0, dataProcessor.index),
          color: const Color(0xFFF7B733), // Color nuevo para diferenciar
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralPico
          valleyThreshold: -0.5, // â­ umbralValle
        ),

        // NUEVO: GrÃ¡fica para el filtro de 4to orden
        GraphCard(
          title: 'AcelerÃ³metro (Filtro 4to Orden)',
          data: dataProcessor.accMagnitudeListFiltered4thOrder.sublist(0, dataProcessor.index),
          color: const Color(0xFF8FD9A8), // Color nuevo para diferenciar
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralPico
          valleyThreshold: -0.5, // â­ umbralValle
        ),

        GraphCard(
          title: 'AcelerÃ³metro (Filtro 4to Orden + EMA)', // TÃ­tulo actualizado para mayor claridad
          data: dataProcessor.accMagnitudeListFiltered.sublist(0, dataProcessor.index),
          color: const Color(0xFF4ECDC4),
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralPico
          valleyThreshold: -0.5, // â­ umbralValle
        ),
        const SizedBox(height: 20),

        // SecciÃ³n de Giroscopio
        SectionTitle(
          title: 'Datos del Giroscopio',
          icon: Icons.rotate_right,
          color: const Color(0xFFFF6B6B),
        ),
        GraphCard(
          title: 'Giroscopio (SeÃ±al Original)',
          data: dataProcessor.gyroMagnitudeListDesfasada,
          color: const Color(0xFFFF6B6B),
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralGyroPico (seÃ±al original, mÃ¡s permisivo)
          valleyThreshold: -1.0, // â­ SimÃ©trico para valles de gyro
        ),
        GraphCard(
          title: 'Giroscopio (SeÃ±al Filtrada)',
          data: dataProcessor.ventanaGyroXYZFiltradaList,
          color: const Color(0xFFFF8E53),
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralGyroPico
          valleyThreshold: -1.0, // â­ SimÃ©trico para valles de gyro
        ),
        const SizedBox(height: 20),

        // SecciÃ³n de AnÃ¡lisis
        SectionTitle(
          title: 'AnÃ¡lisis de Pasos',
          icon: Icons.analytics,
          color: const Color(0xFFFFD93D),
        ),
        GraphCard(
          title: 'DetecciÃ³n: Cruces, Picos y Valles',
          data: dataProcessor.unionCrucesPicosVallesListFiltradoTotal,
          color: const Color(0xFF9C27B0),
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralPico (datos ya procesados)
          valleyThreshold: -0.5, // â­ umbralValle (datos ya procesados)
        ),
        GraphCard(
          title: 'DetecciÃ³n: Cruces, Picos y Valles(sin simbolos consecutivos)',
          data: dataProcessor.primeraFilaMatrizOrdenada,
          color: const Color(0xFF9C27B0),
          graphBuilder: graphBuilder,
          peakThreshold: 1.0, // â­ umbralPico (datos ya procesados)
          valleyThreshold: -0.5, // â­ umbralValle (datos ya procesados)
        ),

        // GrÃ¡fico de ventana especÃ­fica si estÃ¡ seleccionada
        if (selectedWindowIndex != null &&
            dataProcessor.matrizsignalfiltertotal.length > selectedWindowIndex!) ...[
          const SizedBox(height: 20),
          SectionTitle(
            title: 'Ventana EspecÃ­fica',
            icon: Icons.view_module,
            color: const Color(0xFF00BCD4),
          ),
          GraphCard(
            title: 'Ventana ${selectedWindowIndex! + 1} - AnÃ¡lisis Detallado',
            data: dataProcessor.matrizsignalfiltertotal[selectedWindowIndex!],
            color: const Color(0xFF00BCD4),
            graphBuilder: graphBuilder,
            peakThreshold: 1.0, // â­ umbralPico (datos estabilizados)
            valleyThreshold: -0.5, // â­ umbralValle (datos estabilizados)
          ),
        ],
      ],
    );
  }

  Widget _buildRecordingIndicator() {
    return Container(
      padding: const EdgeInsets.all(40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: pulseAnimation,
            builder: (context, child) {
              return Transform.scale(
                scale: pulseAnimation.value,
                child: Icon(
                  Icons.show_chart,
                  size: 80,
                  color: Colors.white.withValues(alpha: 0.3),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          Text(
            'Grabando datos...',
            style: TextStyle(
              fontSize: 18,
              color: Colors.white.withValues(alpha: 0.7),
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Los grÃ¡ficos se mostrarÃ¡n cuando detengas la grabaciÃ³n',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}


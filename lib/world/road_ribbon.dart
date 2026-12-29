import 'package:flutter_scene/scene.dart';

import '../core/ribbon_data.dart';

MeshGeometry ribbonMesh(RibbonData data) => MeshGeometry.fromArrays(
  positions: data.positions,
  normals: data.normals,
  texCoords: data.texCoords,
  texCoords1: data.texCoords1,
  tangents: data.tangents,
  colors: data.colors,
  indices: data.indices,
  retainCpuData: false,
);

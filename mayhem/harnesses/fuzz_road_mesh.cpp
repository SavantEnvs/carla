// Road mesh / prop generation from a parsed OpenDRIVE map (carla::road::Map::GenerateMesh,
// GetAllCrosswalkMesh, GetTreesTransform, GenerateOrderedChunkedMeshInLocations,
// GenerateLineMarkings): the code the Digital Twin / map generation tools run on an .xodr.
#include "carla/opendrive/OpenDriveParser.h"
#include "carla/road/Map.h"
#include "carla/rpc/OpendriveGenerationParameters.h"

#include <cstddef>
#include <cstdint>
#include <exception>
#include <string>
#include <string_view>
#include <vector>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  // LibCarla reports invalid map data by throwing (carla/Exception.h throw_exception, the
  // LIBCARLA_ASSERT_THROW checks in carla/Debug.h), which its clients catch.
  try {
    auto map = carla::opendrive::OpenDriveParser::Load(
        std::string_view(reinterpret_cast<const char *>(data), size));
    if (!map) {
      return 0;
    }
    // Bound the work per input: every generator below walks each road in vertex_distance steps,
    // so one mutated length="1e9" attribute can turn an input into minutes of mesh building. Maps
    // whose roads add up to more than
    // kMaxTotalRoadLength metres (the repo's TemplateOpenDrive.xodr is 254 m over 10 roads) are
    // parsed but not meshed; opendrive_load still covers the parser and queries for those.
    constexpr double kMaxTotalRoadLength = 2000.0;
    double total_length = 0.0;
    for (const auto &road : map->GetData().GetRoads()) {
      const double len = road.second.GetLength();
      if (!(len >= 0.0)) {
        return 0;
      }
      total_length += len;
    }
    if (total_length > kMaxTotalRoadLength) {
      return 0;
    }
    // 10 m between mesh vertices (upstream's tools default to 2 m): coarser meshes still run every
    // generator branch, five times cheaper per input.
    constexpr double kVertexDistance = 10.0;
    // Map::Filter*ByPosition takes the box in Unreal axes: minpos.y > y > maxpos.y.
    const carla::geom::Vector3D minpos(-1e6f, 1e6f, -1e6f);
    const carla::geom::Vector3D maxpos(1e6f, -1e6f, 1e6f);
    map->GetTreesTransform(minpos, maxpos, 10.0f, 2.0f);
    map->GetTreesTransform(minpos, maxpos, 10.0f, 2.0f, 1.0f, true, true);
    map->GenerateMesh(kVertexDistance);
    map->GetAllCrosswalkMesh();
    carla::rpc::OpendriveGenerationParameters params;
    params.vertex_distance = kVertexDistance;
    params.max_road_length = 50.0;
    params.additional_width = 0.6;
    params.smooth_junctions = true;
    params.enable_mesh_visibility = true;
    // Each junction with more than two connections is meshed by Map::SDFToMesh at a fixed 75-step
    // resolution that the parameters cannot change: about 1 s per junction under ASan (the
    // template map's one junction is 950 ms of its 970 ms). So inputs with such a junction run
    // this generator only when their size is a multiple of 4, and never with more than
    // kMaxMeshedJunctions junctions: every other generator still runs on every input, and the
    // fuzzer still reaches SDFToMesh, at a quarter of the cost per exec.
    constexpr size_t kMaxMeshedJunctions = 2;
    bool sdf_junction = false;
    for (const auto &junction : map->GetData().GetJunctions()) {
      sdf_junction = sdf_junction || junction.second.GetConnections().size() > 2;
    }
    if (map->GetData().GetJunctions().size() <= kMaxMeshedJunctions &&
        (!sdf_junction || size % 4 == 0)) {
      map->GenerateOrderedChunkedMeshInLocations(params, minpos, maxpos);
    }
    std::vector<std::string> info;
    map->GenerateLineMarkings(params, minpos, maxpos, info);
  } catch (const std::exception &) {
  }
  return 0;
}

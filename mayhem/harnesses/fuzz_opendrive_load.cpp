// OpenDRIVE (.xodr) parser + road map queries: carla::opendrive::OpenDriveParser::Load.
#include "carla/opendrive/OpenDriveParser.h"
#include "carla/road/Map.h"

#include <cstddef>
#include <cstdint>
#include <exception>
#include <string_view>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  // LibCarla reports invalid map data by throwing (carla/Exception.h throw_exception, the
  // LIBCARLA_ASSERT_THROW checks in carla/Debug.h), which its clients catch.
  try {
    auto map = carla::opendrive::OpenDriveParser::Load(
        std::string_view(reinterpret_cast<const char *>(data), size));
    if (!map) {
      return 0;
    }
    auto topology = map->GenerateTopology();
    for (size_t i = 0; i < topology.size() && i < 32; ++i) {
      const auto &wp = topology[i].first;
      map->ComputeTransform(wp);
      map->GetNext(wp, 2.0);
      map->GetSuccessors(wp);
      map->GetLeft(wp);
      map->GetRight(wp);
      map->GetLaneWidth(wp);
    }
    auto entries = map->GenerateWaypointsOnRoadEntries();
    for (size_t i = 0; i < entries.size() && i < 32; ++i) {
      map->GetPrevious(entries[i], 1.0);
    }
    map->GetAllCrosswalkZones();
    map->GetJunctionsBoundingBoxes();
  } catch (const std::exception &) {
  }
  return 0;
}

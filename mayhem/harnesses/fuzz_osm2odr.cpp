// OpenStreetMap XML -> OpenDRIVE converter (osm2odr::ConvertOSMToOpenDRIVE, used by the
// Digital Twin tool), then the generated OpenDRIVE is loaded back through the parser.
#include "OSM2ODR.h"
#include "carla/opendrive/OpenDriveParser.h"
#include "carla/road/Map.h"

#include <cstddef>
#include <cstdint>
#include <stdexcept>
#include <string>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  osm2odr::OSM2ODRSettings settings;
  settings.default_sidewalk_width = 2.0;
  settings.elevation_layer_height = 7.5;
  settings.generate_traffic_lights = true;
  std::string odr;
  try {
    // OSM2ODR.h: "Throws std::runtime_error when the input cannot be parsed."
    odr = osm2odr::ConvertOSMToOpenDRIVE(
        std::string(reinterpret_cast<const char *>(data), size), settings);
  } catch (const std::runtime_error &) {
    return 0;
  }
  auto map = carla::opendrive::OpenDriveParser::Load(odr);
  if (map) {
    map->GenerateTopology();
  }
  return 0;
}

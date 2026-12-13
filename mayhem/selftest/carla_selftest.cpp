// Known-answer self-test for the LibCarla code the fuzz targets reach. Prints one "name value" line
// per check; mayhem/test.sh compares them with mayhem/selftest/expected/*.txt.
#include "OSM2ODR.h"
#include "carla/multigpu/frameDataCodec.h"
#include "carla/multigpu/frameTime.h"
#include "carla/opendrive/OpenDriveParser.h"
#include "carla/road/Map.h"
#include "carla/Buffer.h"
#include "carla/sensor/Deserializer.h"
#include "carla/sensor/data/Image.h"

#include <cstdio>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

static std::string ReadFile(const char *path) {
  std::ifstream f(path, std::ios::binary);
  std::stringstream ss;
  ss << f.rdbuf();
  return ss.str();
}

static void Report(const carla::road::Map &map, const std::string &prefix) {
  std::cout << prefix << "waypoints_2m " << map.GenerateWaypoints(2.0).size() << "\n";
  std::cout << prefix << "topology " << map.GenerateTopology().size() << "\n";
  std::cout << prefix << "road_entries " << map.GenerateWaypointsOnRoadEntries().size() << "\n";
  std::cout << prefix << "junction_boxes " << map.GetJunctionsBoundingBoxes().size() << "\n";
  std::cout << prefix << "crosswalk_points " << map.GetAllCrosswalkZones().size() << "\n";
  auto mesh = map.GenerateMesh(2.0);
  std::cout << prefix << "mesh_vertices " << mesh.GetVerticesNum() << "\n";
  const carla::geom::Vector3D minpos(-1e6f, 1e6f, -1e6f), maxpos(1e6f, -1e6f, 1e6f);
  const size_t trees = map.GetTreesTransform(minpos, maxpos, 10.0f, 2.0f).size();
  std::cout << prefix << "trees " << trees << "\n";
}

int main(int argc, char **argv) {
  if (argc != 3) {
    std::fprintf(stderr, "usage: %s xodr|osm|multigpu|sensor <file>\n", argv[0]);
    return 2;
  }
  const std::string mode = argv[1];
  const std::string data = ReadFile(argv[2]);
  if (mode == "xodr") {
    auto map = carla::opendrive::OpenDriveParser::Load(data);
    std::cout << "xodr_loaded " << (map ? 1 : 0) << "\n";
    if (map) Report(*map, "xodr_");
  } else if (mode == "osm") {
    osm2odr::OSM2ODRSettings settings;
    settings.default_sidewalk_width = 2.0;
    settings.generate_traffic_lights = true;
    const std::string odr = osm2odr::ConvertOSMToOpenDRIVE(data, settings);
    size_t roads = 0;
    for (size_t p = odr.find("<road "); p != std::string::npos; p = odr.find("<road ", p + 1)) ++roads;
    std::cout << "osm_xodr_roads " << roads << "\n";
    auto map = carla::opendrive::OpenDriveParser::Load(odr);
    std::cout << "osm_xodr_loaded " << (map ? 1 : 0) << "\n";
    if (map) Report(*map, "osm_");
  } else if (mode == "multigpu") {
    carla::multigpu::FrameTime ft;
    auto r = carla::multigpu::ReadFrameData(
        reinterpret_cast<const uint8_t *>(data.data()), data.size(),
        [&](uint8_t id, std::istream &in, uint32_t size) {
          if (id == carla::multigpu::FrameTime::kPacketId) return ft.Read(in, size);
          return false;
        });
    std::cout << "multigpu_status " << carla::multigpu::FrameDataStatusName(r.status) << "\n";
    std::cout << "multigpu_skipped " << r.skipped << "\n";
    std::cout << "multigpu_frame " << (r.frame ? *r.frame : 0) << "\n";
    std::cout << "multigpu_frametime_frame " << ft.frame << "\n";
  } else if (mode == "sensor") {
    auto d = carla::sensor::Deserializer::Deserialize(
        carla::Buffer(reinterpret_cast<const unsigned char *>(data.data()), data.size()));
    auto img = std::dynamic_pointer_cast<carla::sensor::data::Image>(d);
    std::cout << "sensor_frame " << d->GetFrame() << "\n";
    std::cout << "sensor_image_width " << (img ? img->GetWidth() : 0) << "\n";
    std::cout << "sensor_image_height " << (img ? img->GetHeight() : 0) << "\n";
    std::cout << "sensor_image_pixel3_r " << (img ? int((*img)[3].r) : -1) << "\n";
  } else {
    return 2;
  }
  return 0;
}

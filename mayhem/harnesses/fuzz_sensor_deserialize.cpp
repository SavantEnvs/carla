// Sensor stream payloads the client receives from the server: carla::sensor::Deserializer
// dispatches on the serialized sensor header to every s11n deserializer (images, lidar, radar,
// DVS, GNSS, IMU, V2X, episode state, collision, ...); the decoded data is then read.
#include "carla/Buffer.h"
#include "carla/sensor/Deserializer.h"
#include "carla/sensor/SensorData.h"
#include "carla/sensor/s11n/SensorHeaderSerializer.h"
#include "carla/sensor/data/Image.h"
#include "carla/sensor/data/LidarMeasurement.h"
#include "carla/sensor/data/SemanticLidarMeasurement.h"
#include "carla/sensor/data/RadarMeasurement.h"
#include "carla/sensor/data/DVSEventArray.h"

#include <cstddef>
#include <cstdint>
#include <exception>
#include <memory>

// The decoded data is consumed through the sensor classes' own accessors (the ones the Python
// API exposes), so any read past the payload happens inside LibCarla, not in this harness.
template <typename LidarT>
static void ReadLidar(const LidarT &lidar) {
  volatile float angle = lidar.GetHorizontalAngle();
  (void)angle;
  const auto channels = lidar.GetChannelCount();
  volatile size_t points = 0;
  for (size_t ch = 0; ch < channels && ch < 1024; ++ch) {
    points += lidar.GetPointCount(ch);
  }
  (void)points;
}

static void Consume(const carla::SharedPtr<carla::sensor::SensorData> &data) {
  using namespace carla::sensor::data;
  if (auto image = std::dynamic_pointer_cast<Image>(data)) {
    volatile auto w = image->GetWidth(), h = image->GetHeight();
    volatile float fov = image->GetFOVAngle();
    (void)w; (void)h; (void)fov;
  } else if (auto lidar = std::dynamic_pointer_cast<LidarMeasurement>(data)) {
    ReadLidar(*lidar);
  } else if (auto slidar = std::dynamic_pointer_cast<SemanticLidarMeasurement>(data)) {
    ReadLidar(*slidar);
  } else if (auto radar = std::dynamic_pointer_cast<RadarMeasurement>(data)) {
    volatile size_t n = radar->GetDetectionAmount();
    (void)n;
  } else if (auto dvs = std::dynamic_pointer_cast<DVSEventArray>(data)) {
    volatile size_t n = dvs->ToArray().size();
    (void)n;
  }
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  // SensorHeaderSerializer.h: the Header is "the meta-information (header) sent with all the
  // sensor data"; RawData reads it unconditionally, so a message always carries at least that much.
  if (size < carla::sensor::s11n::SensorHeaderSerializer::header_offset) {
    return -1;
  }
  carla::Buffer buffer(data, size);
  carla::SharedPtr<carla::sensor::SensorData> result;
  try {
    result = carla::sensor::Deserializer::Deserialize(std::move(buffer));
  } catch (const std::exception &) {
    // Deserializers reject malformed payloads by throwing (NoopSerializer, size checks).
    return 0;
  }
  if (!result) return 0;
  result->GetFrame();
  result->GetTimestamp();
  result->GetSensorTransform();
  Consume(result);
  return 0;
}

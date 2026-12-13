// Multi-GPU primary -> secondary server wire format: the SEND_FRAME payload reader
// (ReadFrameData + every packet reader) and the LOAD_MAP / EPISODE_READY command payloads.
#include "carla/multigpu/commands.h"
#include "carla/multigpu/frameDataCodec.h"
#include "carla/multigpu/frameTime.h"
#include "carla/multigpu/mirrorPackets.h"
#include "carla/multigpu/sensorSync.h"
#include "carla/multigpu/worldState.h"

#include <cstddef>
#include <cstdint>
#include <istream>
#include <string_view>

using namespace carla::multigpu;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  FrameTime frame_time;
  SensorTicks ticks;
  SensorStates states;
  WorldGlobals globals;
  WorldObjects objects;
  ActorAppearances appearances;
  MirroredPositions positions;
  MirroredVehicleParts parts;
  ReadFrameData(data, size, [&](uint8_t id, std::istream &in, uint32_t packet_size) {
    switch (id) {
      case FrameTime::kPacketId: return frame_time.Read(in, packet_size);
      case SensorTicks::kPacketId: return ticks.Read(in, packet_size);
      case SensorStates::kPacketId: return states.Read(in, packet_size);
      case WorldGlobals::kPacketId: return globals.Read(in, packet_size);
      case WorldObjects::kPacketId: return objects.Read(in, packet_size);
      case ActorAppearances::kPacketId: return appearances.Read(in, packet_size);
      case MirroredPositions::kPacketId: return positions.Read(in, packet_size);
      case MirroredVehicleParts::kPacketId: return parts.Read(in, packet_size);
      default: return false;
    }
  });
  const std::string_view payload(reinterpret_cast<const char *>(data), size);
  ParseLoadMapPayload(payload);
  ParseEpisodeReadyMessage(payload);
  return 0;
}

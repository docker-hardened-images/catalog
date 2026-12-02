// Exercise the generated reader independently of scanner package identities.
#include <cstdint>
#include <iostream>
#include <memory>

#include <thrift/protocol/TCompactProtocol.h>
#include <thrift/transport/TBufferTransports.h>

#include "parquet_types.h"

using apache::thrift::protocol::TCompactProtocol;
using apache::thrift::protocol::TType;
using apache::thrift::transport::TMemoryBuffer;
using apache::thrift::transport::TTransportException;

// Isolate allocation in generated code from transport-level size checks. The
// protocol announces a bounded list, then simulates an interrupted first read.
class InterruptedListProtocol : public TCompactProtocol {
 public:
  explicit InterruptedListProtocol(std::shared_ptr<TMemoryBuffer> buffer)
      : TCompactProtocol(std::move(buffer)) {}

  uint32_t readListBegin(TType& type, uint32_t& size) {
    type = apache::thrift::protocol::T_I64;
    size = 4096;
    return 0;
  }

  uint32_t readI64(int64_t&) {
    throw TTransportException(TTransportException::END_OF_FILE);
  }
};

int main() {
  auto buffer = std::make_shared<TMemoryBuffer>();
  // Compact field header: field 2, LIST (SizeStatistics repetition histogram).
  const uint8_t field[] = {0x29};
  buffer->write(field, sizeof(field));
  InterruptedListProtocol protocol(buffer);
  parquet::format::SizeStatistics stats;
  bool interrupted = false;
  try {
    stats.read(&protocol);
  } catch (const TTransportException& e) {
    interrupted = e.getType() == TTransportException::END_OF_FILE;
  }
  if (!interrupted || stats.repetition_level_histogram.capacity() > 1024 ||
      stats.repetition_level_histogram.size() > 1) {
    std::cerr << "generated list reader preallocated the announced count: size="
              << stats.repetition_level_histogram.size() << " capacity="
              << stats.repetition_level_histogram.capacity() << '\n';
    return 1;
  }
  std::cout << "generated reader bounded: size="
            << stats.repetition_level_histogram.size() << " capacity="
            << stats.repetition_level_histogram.capacity() << '\n';
}

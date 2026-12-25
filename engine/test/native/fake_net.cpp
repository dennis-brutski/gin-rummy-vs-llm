// Stands in for the network of bin/native/fastnet.rs in the tests, without rustc: only the memory that its layers are
// copied to. Like there, nothing is freed.
#include <cstddef>
#include <vector>

struct Layer { std::vector<float> columns, biases; };
struct Net { std::vector<Layer> layers; };

extern "C" Net* net_new(size_t, size_t) { return new Net; }
extern "C" float* net_layer(Net* net, size_t ins, size_t outs) {
  net->layers.push_back({std::vector<float>(ins * outs), std::vector<float>(outs)});
  return net->layers.back().columns.data();
}
extern "C" float* net_bias(Net* net) { return net->layers.back().biases.data(); }

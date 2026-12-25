// Stands in for bin/native/card.cpp in the tests, without PyTorch: the same sums in the same order as fastnet.rs.
// Device `cuda` starts but fails at its third batch, `none` finds no card.
#include <cstddef>
#include <cstring>
#include <vector>

struct Layer { size_t ins, outs; const float *columns, *biases; };
struct Card { std::vector<Layer> layers; bool fails; int batches; };

extern "C" const char* card_new(const char* device, Card** out) {
  if (!strcmp(device, "none")) return "no usable card";
  *out = new Card{{}, !strcmp(device, "cuda"), 0};
  return nullptr;
}
extern "C" const char* card_layer(Card* card, size_t ins, size_t outs, const float* columns, const float* biases) {
  card->layers.push_back({ins, outs, columns, biases});
  return nullptr;
}
extern "C" const char* card_run(Card* card, size_t pieces, const float* const* inputs, const size_t* rows, float* const* outputs) {
  if (card->fails && ++card->batches == 3) return "out of memory (pretended)";
  for (size_t p = 0; p < pieces; p++) {
    const size_t in = card->layers.front().ins, out = card->layers.back().outs;
    for (size_t r = 0; r < rows[p]; r++) {
      std::vector<float> x(inputs[p] + r * in, inputs[p] + (r + 1) * in);
      for (size_t l = 0; l < card->layers.size(); l++) {
        const Layer& layer = card->layers[l];
        if (l) for (float& v : x) v = v > 0 ? v : 0;
        std::vector<float> y(layer.biases, layer.biases + layer.outs);
        for (size_t i = 0; i < layer.ins; i++)
          if (x[i] != 0) for (size_t o = 0; o < layer.outs; o++) y[o] += layer.columns[i * layer.outs + o] * x[i];
        x = y;
      }
      memcpy(outputs[p] + r * out, x.data(), out * sizeof(float));
    }
  }
  return nullptr;
}

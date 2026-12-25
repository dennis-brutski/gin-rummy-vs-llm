// The network on the graphics card, through the C++ part of the PyTorch in train/.venv, for batch.rs.
// train/net/build_native.py builds it. Every function returns null, or why it failed (valid until the next call).
#include <torch/torch.h>

#include <cstring>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

struct Card {
  torch::Device device;
  // Per layer the weights, inputs x outputs, and the biases.
  std::vector<std::pair<torch::Tensor, torch::Tensor>> layers;
  // The rows of a batch in main memory, kept for the next one. Pinned for the card, which copies such memory faster.
  torch::Tensor inputs, outputs;
};

namespace {

std::string message;

template <typename Work>
const char* attempt(Work work) {
  try {
    work();
    return nullptr;
  } catch (const std::exception& e) {
    message = e.what();
  } catch (...) {
    message = "an unknown error";
  }
  return message.c_str();
}

// Room for `rows` rows in `kept`, which grows when it must.
void make_room(torch::Tensor& kept, int64_t rows, int64_t columns, bool pinned) {
  if (kept.defined() && kept.size(0) >= rows) return;
  kept = torch::empty({rows + rows / 2, columns}, torch::TensorOptions().dtype(torch::kFloat32).pinned_memory(pinned));
}

}  // namespace

// `device`: cuda or cpu. There is no way from cuda back to the processor: without a usable card this fails.
extern "C" const char* card_new(const char* device, Card** out) {
  return attempt([&] {
    const std::string name(device);
    if (name != "cuda" && name != "cpu") throw std::runtime_error("unknown device " + name + ": use cuda or cpu");
    if (name == "cuda" && !torch::cuda::is_available())
      throw std::runtime_error("device cuda, but PyTorch finds no usable NVIDIA graphics card (does nvidia-smi show it?)");
    Card* card = new Card{torch::Device(name), {}, {}, {}};
    // Something small, so that a card that does not work is found now.
    if ((torch::ones({2}, torch::TensorOptions().device(card->device)) * 2).sum().item<float>() != 4)
      throw std::runtime_error("device " + name + " computes wrong numbers");
    *out = card;
  });
}

// The next layer; `columns` has the `outs` weights of the first input, then those of the second and so on.
extern "C" const char* card_layer(Card* card, size_t ins, size_t outs, const float* columns, const float* biases) {
  return attempt([&] {
    const auto copy = [&](const float* from, std::vector<int64_t> sizes) {
      return torch::from_blob(const_cast<float*>(from), sizes, torch::kFloat32).clone().to(card->device);
    };
    const auto in = static_cast<int64_t>(ins), out = static_cast<int64_t>(outs);
    card->layers.emplace_back(copy(columns, {in, out}), copy(biases, {out}));
  });
}

// Runs the network on `pieces` blocks of rows as one batch. Only one thread may call it.
extern "C" const char* card_run(Card* card, size_t pieces, const float* const* inputs, const size_t* rows, float* const* outputs) {
  return attempt([&] {
    torch::InferenceMode no_gradients;
    int64_t total = 0;
    for (size_t p = 0; p < pieces; p++) total += static_cast<int64_t>(rows[p]);
    const int64_t ins = card->layers.front().first.size(0), outs = card->layers.back().first.size(1);
    make_room(card->inputs, total, ins, card->device.is_cuda());
    make_room(card->outputs, total, outs, card->device.is_cuda());

    float* to = card->inputs.data_ptr<float>();
    for (size_t p = 0; p < pieces; p++) {
      std::memcpy(to, inputs[p], rows[p] * ins * sizeof(float));
      to += rows[p] * ins;
    }
    torch::Tensor x = card->inputs.narrow(0, 0, total).to(card->device, /*non_blocking=*/true);
    for (size_t l = 0; l < card->layers.size(); l++) {
      if (l > 0) x = torch::relu(x);
      x = torch::addmm(card->layers[l].second, x, card->layers[l].first);
    }
    // Waits until the card is done.
    card->outputs.narrow(0, 0, total).copy_(x);
    const float* from = card->outputs.data_ptr<float>();
    for (size_t p = 0; p < pieces; p++) {
      std::memcpy(outputs[p], from, rows[p] * outs * sizeof(float));
      from += rows[p] * outs;
    }
  });
}

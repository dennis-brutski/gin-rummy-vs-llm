"""Builds the two libraries of the recorder into train/runs/native/, for this PC's processor:

    uv run net/build_native.py            both
    uv run net/build_native.py --no-card  only the playouts, without PyTorch

libfastnet.so: the playouts (engine/bin/native/playout.rs), with rustc.
libcardnet.so: the network on the graphics card (card.cpp), with g++ and the PyTorch in train/.venv; no nvcc needed.
"""
import argparse
import pathlib
import subprocess

SOURCES = pathlib.Path(__file__).resolve().parents[2] / 'engine' / 'bin' / 'native'
OUT = pathlib.Path(__file__).resolve().parents[1] / 'runs' / 'native'
FASTNET = OUT / 'libfastnet.so'
CARDNET = OUT / 'libcardnet.so'


def rust_command():
    return ['rustc', '--edition', '2021', '-O', '-C', 'target-cpu=native', '-C', 'panic=abort', '--crate-type', 'cdylib',
            str(SOURCES / 'playout.rs'), '-o', str(FASTNET)]


def card_command(headers, libraries, new_abi, cuda):
    """`headers` and `libraries` are PyTorch's folders; `new_abi`: whether it was built with the C++11 strings."""
    names = ['torch', 'torch_cpu', 'c10'] + (['torch_cuda', 'c10_cuda'] if cuda else [])
    return ['g++', '-std=c++20', '-O2', '-shared', '-fPIC', f'-D_GLIBCXX_USE_CXX11_ABI={int(new_abi)}',
            *(f'-I{h}' for h in headers), str(SOURCES / 'card.cpp'), '-o', str(CARDNET),
            *(f'-L{l}' for l in libraries), *(f'-Wl,-rpath,{l}' for l in libraries),
            # Keeps torch_cuda, which registers itself for the card when loaded: nothing in card.cpp names it.
            '-Wl,--no-as-needed', *(f'-l{n}' for n in names)]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--no-card', action='store_true')
    a = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    commands = [rust_command()]
    if not a.no_card:
        import torch
        from torch.utils import cpp_extension
        cuda = torch.version.cuda is not None
        if not cuda:
            print('this PyTorch has no CUDA: the library will only do NET_DEVICE=cpu')
        commands.append(card_command(cpp_extension.include_paths(), cpp_extension.library_paths(),
                                     torch.compiled_with_cxx11_abi(), cuda))
    for command in commands:
        print(' '.join(command), flush=True)
        try:
            subprocess.run(command, check=True)
        except FileNotFoundError:
            raise SystemExit(f'{command[0]} is not installed (see train/README.md)') from None
        except subprocess.CalledProcessError:
            raise SystemExit(f'{command[0]} failed (above)') from None
    print(f'built into {OUT}')


if __name__ == '__main__':
    main()

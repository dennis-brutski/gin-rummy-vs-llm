import unittest

from net.build_native import CARDNET, card_command, rust_command


class BuildNativeTest(unittest.TestCase):
    def test_the_card_library_keeps_the_part_of_pytorch_for_the_card(self):
        command = card_command(['/torch/include'], ['/torch/lib'], True, True)
        # Without the first option the linker drops torch_cuda, and PyTorch finds no card.
        self.assertLess(command.index('-Wl,--no-as-needed'), command.index('-ltorch_cuda'))
        for part in '-I/torch/include', '-L/torch/lib', '-Wl,-rpath,/torch/lib', '-D_GLIBCXX_USE_CXX11_ABI=1', str(CARDNET):
            self.assertIn(part, command)

    def test_without_cuda_there_is_nothing_to_link_for_it(self):
        command = card_command([], [], False, False)
        self.assertFalse([part for part in command if 'cuda' in part])
        self.assertIn('-D_GLIBCXX_USE_CXX11_ABI=0', command)

    def test_a_panic_ends_the_program(self):
        # Otherwise isolates would wait for ever for a thread that is gone.
        self.assertIn('panic=abort', rust_command())


if __name__ == '__main__':
    unittest.main()

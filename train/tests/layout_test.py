import unittest

from net import layout


class LayoutTest(unittest.TestCase):
    def test_sizes(self):
        self.assertEqual((layout.INPUTS, layout.OUTPUTS), (640, 160))

    def test_blocks_train_net_needs(self):
        self.assertEqual(layout.KNOCK_OR_GIN, slice(55, 160))
        self.assertEqual(layout.CAREFUL_MOVE, slice(480, 640))

    def test_24_swaps_each_a_permutation(self):
        inputs, outputs = layout.suit_swaps()
        self.assertEqual((len(inputs), len(outputs)), (24, 24))
        for swaps, size in (inputs, 640), (outputs, 160):
            for swap in swaps:
                self.assertEqual(sorted(swap), list(range(size)))
            self.assertEqual(len(set(map(tuple, swaps))), 24)

    def test_the_unchanged_order_changes_nothing(self):
        inputs, outputs = layout.suit_swaps()
        self.assertEqual(inputs[0], list(range(640)))
        self.assertEqual(outputs[0], list(range(160)))

    def test_one_other_swap(self):
        # Order 9 of the suits is 1, 2, 3, 0. The numbers are those the trained weights were made with, not read
        # from the layout.
        inputs, outputs = layout.suit_swaps()
        cards = [*range(13, 52), *range(13)]

        def block(at):
            return [at + c for c in cards]

        out = [0, 1, 2, *block(3), *block(55), *block(107), 159]
        self.assertEqual(outputs[9], out)
        self.assertEqual(inputs[9], [
            *block(0), *block(52), *block(104), *block(156), *block(208), *block(260), *range(312, 319),
            *block(319), *block(371), *range(423, 428), *block(428), *(480 + o for o in out)])


if __name__ == '__main__':
    unittest.main()

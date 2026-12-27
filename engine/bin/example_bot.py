#!/usr/bin/env python3
"""The smallest bot for gin-bot: it plays a random legal move, and goes gin or
knocks when it can.

    gin-bot match --vs "python3 example_bot.py"

Every line on standard input is a JSON object. A "move" message is a question:
the answer is one line with one of its "legal" moves. A "handOver" message
tells how a hand ended and gets no answer. One process plays one game.
"""
import json
import random
import sys

sys.stdin.reconfigure(encoding="utf-8")


def choose(legal):
    for ending in ("gin", "knock"):
        for move in legal:
            if move.startswith(ending):
                return move
    return random.choice(legal)


for line in sys.stdin:
    message = json.loads(line)
    if message["type"] == "move":
        # flush: without it the answer would wait in a buffer.
        print(json.dumps({"move": choose(message["legal"])}), flush=True)

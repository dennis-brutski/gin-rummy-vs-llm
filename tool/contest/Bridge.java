package ginrummy;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.util.ArrayList;
import java.util.StringJoiner;

/**
 * Lets a bot of the EAAI 2021 gin rummy contest play in our engine. Reads one
 * line per decision and answers with one line; see
 * engine/bin/src/contest_player.dart. The bot sees the same calls, in the same
 * order, as in the contest's GinRummyGame, except for the melds and layoffs at
 * the end of a hand.
 */
public class Bridge {
	public static void main(String[] args) throws Exception {
		GinRummyPlayer bot = (GinRummyPlayer) Class.forName("ginrummy." + args[0]).getDeclaredConstructor().newInstance();
		PrintStream answers = System.out;
		System.setOut(System.err); // What the bot prints is not an answer.
		BufferedReader in = new BufferedReader(new InputStreamReader(System.in));
		int seat = 0;
		String line;
		while ((line = in.readLine()) != null) {
			String answer = "ok";
			for (String part : line.split(";")) {
				String[] w = part.split(" ");
				switch (w[0]) {
				case "start": {
					seat = Integer.parseInt(w[1]);
					Card[] cards = new Card[w.length - 3];
					for (int i = 0; i < cards.length; i++) cards[i] = card(w[i + 3]);
					bot.startGame(seat, Integer.parseInt(w[2]), cards);
					break;
				}
				case "scores":
					bot.reportScores(new int[] { Integer.parseInt(w[1]), Integer.parseInt(w[2]) });
					break;
				case "draw":
					bot.reportDraw(Integer.parseInt(w[1]), w[2].equals("-") ? null : card(w[2]));
					break;
				case "discard":
					bot.reportDiscard(Integer.parseInt(w[1]), card(w[2]));
					break;
				case "offer":
					answer = bot.willDrawFaceUpCard(card(w[1])) ? "yes" : "no";
					break;
				case "turn": {
					Card discard = bot.getDiscard();
					bot.reportDiscard(seat, discard);
					ArrayList<ArrayList<Card>> melds = bot.getFinalMelds();
					answer = melds == null ? "discard " + discard : "knock " + discard + " " + text(melds);
					break;
				}
				default:
					throw new IllegalArgumentException(part);
				}
			}
			answers.println(answer);
			answers.flush();
		}
	}

	private static Card card(String text) {
		Card card = Card.strCardMap.get(text);
		if (card == null) throw new IllegalArgumentException("not a card: " + text);
		return card;
	}

	private static String text(ArrayList<ArrayList<Card>> melds) {
		StringJoiner all = new StringJoiner("/");
		for (ArrayList<Card> meld : melds) {
			StringJoiner cards = new StringJoiner(" ");
			for (Card card : meld) cards.add(card.toString());
			all.add(cards.toString());
		}
		return all.toString();
	}
}

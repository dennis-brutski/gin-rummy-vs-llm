//! Lets gin-bot play against Gin Against the House: reads one JSON request per
//! line, in the format of his `api`, and answers each with one JSON action.
//!
//! bridge MODELS STRENGTH SEED: the folder of his networks, `tournament` or
//! `grandmaster`, and a whole number.
//!
//! build.sh compiles it inside his repo; house_player.dart talks to it.
use gin_house::{
    api,
    search::{search_best_move, SearchConfig},
    seq_belief::load_global_seq_belief_net,
    two_tower_value::load_global_two_tower_net,
};
use std::io::{BufRead, Write};

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [models, strength, seed] = args.as_slice() else {
        panic!("usage: bridge MODELS STRENGTH SEED");
    };
    let cfg = match strength.as_str() {
        "tournament" => SearchConfig::tournament(),
        "grandmaster" => SearchConfig::grandmaster(),
        other => panic!("unknown strength {other:?}"),
    };
    // Seeds of gin-bot may be negative.
    let mut seed = seed.parse::<i64>().expect("seed") as u64;
    load_global_seq_belief_net(format!("{models}/seq_belief_tier4.bin")).expect("belief net");
    load_global_two_tower_net(format!("{models}/two_tower_val_tier4.bin")).expect("value net");

    let mut out = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let (view, profile, _) = api::parse_move_request(&line.expect("line")).expect("request");
        // Another one for each move.
        seed = seed.wrapping_add(0x9E3779B97F4A7C15);
        let res = search_best_move(&view, &profile, &cfg, seed);
        // Without them he would play on, but weaker.
        assert!(res.neural_active, "networks not in use");
        writeln!(out, "{}", api::action_to_json(res.best_action).stringify()).unwrap();
        out.flush().unwrap();
    }
}

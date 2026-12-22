//! Scratch bridge: one JSON request per line in, one JSON action per line out. Arg 1: tournament | heavy.
use gin_house::{api, search::{search_best_move, SearchConfig}, seq_belief::load_global_seq_belief_net, two_tower_value::load_global_two_tower_net};
use std::io::{BufRead, Write};
fn main() {
    let dir = env!("CARGO_MANIFEST_DIR");
    load_global_seq_belief_net(format!("{dir}/models/seq_belief_tier4.bin")).expect("belief net");
    load_global_two_tower_net(format!("{dir}/models/two_tower_val_tier4.bin")).expect("value net");
    let cfg = match std::env::args().nth(1).as_deref() {
        Some("tournament") => SearchConfig::tournament(),
        Some("heavy") => SearchConfig::tournament_heavy(),
        other => panic!("unknown strength {other:?}"),
    };
    let mut seed: u64 = std::env::args().nth(2).expect("seed").parse().expect("seed");
    let mut out = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let (view, profile, _) = api::parse_move_request(&line.expect("line")).expect("request");
        seed = seed.wrapping_add(0x9E3779B97F4A7C15);
        let res = search_best_move(&view, &profile, &cfg, seed);
        assert!(res.neural_active, "networks not in use");
        writeln!(out, "{}", api::action_to_json(res.best_action).stringify()).unwrap();
        out.flush().unwrap();
    }
}

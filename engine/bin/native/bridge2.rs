//! Scratch bridge with parts switched off. Arg 1: full | rules | nonets | noendgame | few.
use gin_house::{api, belief::OppArchetype, eval::{apex_rollout_action, ApexWeights}, game::FastState, search::{search_best_move, SearchConfig}, seq_belief::load_global_seq_belief_net, two_tower_value::load_global_two_tower_net};
use std::io::{BufRead, Write};
fn main() {
    let dir = env!("CARGO_MANIFEST_DIR");
    let mode = std::env::args().nth(1).expect("mode");
    let mut cfg = SearchConfig::tournament();
    match mode.as_str() {
        "full" | "rules" => {}
        "nonets" => { cfg.use_neural = false; cfg.neural_value_blend = 0.0; cfg.two_tower_blend = 0.0; cfg.rn_exponent = 0.0; }
        "noendgame" => { cfg.use_endgame = false; cfg.use_endgame_cfr = false; }
        "few" => { cfg.stage1_worlds = 40; cfg.stage2_worlds = 120; cfg.extra_batch_worlds = 0; cfg.max_extra_batches = 0; }
        _ => panic!("unknown mode {mode}"),
    }
    if mode != "nonets" {
        load_global_seq_belief_net(format!("{dir}/models/seq_belief_tier4.bin")).expect("belief net");
        load_global_two_tower_net(format!("{dir}/models/two_tower_val_tier4.bin")).expect("value net");
    }
    let w = ApexWeights::default();
    let mut seed: u64 = std::env::args().nth(2).expect("seed").parse().expect("seed");
    let mut out = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let (view, profile, _) = api::parse_move_request(&line.expect("line")).expect("request");
        seed = seed.wrapping_add(0x9E3779B97F4A7C15);
        let action = if mode == "rules" {
            let st = FastState::from_view_and_world(&view, 0, &[]);
            apex_rollout_action(&st, view.score[0], view.score[1], OppArchetype::BalancedExpert, &w)
        } else {
            let r = search_best_move(&view, &profile, &cfg, seed);
            assert_eq!(r.neural_active, mode != "nonets");
            r.best_action
        };
        writeln!(out, "{}", api::action_to_json(action).stringify()).unwrap();
        out.flush().unwrap();
    }
}

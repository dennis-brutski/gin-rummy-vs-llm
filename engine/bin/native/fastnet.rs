// The network's arithmetic: same order of sums as NetWeights.forward, so the same float32 results.
use std::sync::Arc;
/// Per layer the columns (ins * outs) and the biases (outs).
type Layers = Vec<(Vec<f32>, Vec<f32>)>;
pub struct Net { layers: Arc<Layers>, input: Vec<f64>, output: Vec<f32> }
#[no_mangle] pub extern "C" fn net_new(inputs: usize, outputs: usize) -> *mut Net {
    Box::into_raw(Box::new(Net { layers: Arc::new(vec![]), input: vec![0.0; inputs], output: vec![0.0; outputs] }))
}
/// The same network for another isolate: the layers are shared, the input and the output are its own.
#[no_mangle] pub unsafe extern "C" fn net_share(n: *const Net) -> *mut Net {
    let n = &*n;
    Box::into_raw(Box::new(Net { layers: Arc::clone(&n.layers), input: vec![0.0; n.input.len()], output: vec![0.0; n.output.len()] }))
}
/// The last layer, to fill it: only before the network is shared.
unsafe fn last_layer<'a>(n: *mut Net) -> &'a mut (Vec<f32>, Vec<f32>) {
    let n: &'a mut Net = &mut *n;
    let layers: &'a mut Layers = Arc::get_mut(&mut n.layers).expect("the network is shared already");
    layers.last_mut().expect("the network has no layers")
}
/// Adds a layer of zeros; the caller fills the returned columns (ins * outs), then the biases (outs).
#[no_mangle] pub unsafe extern "C" fn net_layer(n: *mut Net, ins: usize, outs: usize) -> *mut f32 {
    let net = &mut *n;
    Arc::get_mut(&mut net.layers).expect("the network is shared already").push((vec![0.0; ins * outs], vec![0.0; outs]));
    last_layer(n).0.as_mut_ptr()
}
#[no_mangle] pub unsafe extern "C" fn net_bias(n: *mut Net) -> *mut f32 { last_layer(n).1.as_mut_ptr() }
#[no_mangle] pub unsafe extern "C" fn net_input(n: *mut Net) -> *mut f64 { let n = &mut *n; n.input.as_mut_ptr() }
#[no_mangle] pub unsafe extern "C" fn net_output(n: *mut Net) -> *mut f32 { let n = &mut *n; n.output.as_mut_ptr() }
#[no_mangle] pub unsafe extern "C" fn net_forward(n: *mut Net) {
    let n = &mut *n;
    let mut x: Vec<f32> = n.input.iter().map(|&v| v as f32).collect();
    let last = n.layers.len() - 1;
    for (i, (w, b)) in n.layers.iter().enumerate() {
        let mut y = b.clone();
        for (v, column) in x.iter().zip(w.chunks_exact(b.len())) {
            if *v != 0.0 { for (o, c) in y.iter_mut().zip(column) { *o += c * v; } }
        }
        if i < last { for o in y.iter_mut() { *o = o.max(0.0); } }
        x = y;
    }
    n.output.copy_from_slice(&x);
}

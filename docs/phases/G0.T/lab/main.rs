fn main() {
    let tier = std::env::args().nth(1).unwrap().parse().unwrap();
    if let Some(name) = std::env::args().nth(2) {
        gt_fixture::events::run(tier, &name);
    } else {
        gt_fixture::bench(tier);
    }
}

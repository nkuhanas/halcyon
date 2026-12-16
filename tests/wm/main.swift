import Darwin
do {
    try checkDesk()
} catch {
    print("FAIL · \(error)")
    exit(1)
}

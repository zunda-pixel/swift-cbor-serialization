/// Runs the checks and stops with a trap if one fails. A trap inside the library ends
/// the program the same way, which is what this is for: bad input must come back as
/// an error.
@main
struct EmbeddedTests {
  static func main() {
    var failed = false
    for check in checks {
      var expectations = Expectations()
      check.run(&expectations)
      for failure in expectations.failures {
        print("failed: " + check.name + ": " + failure)
        failed = true
      }
    }
    if failed { fatalError() }
    print("passed")
  }
}

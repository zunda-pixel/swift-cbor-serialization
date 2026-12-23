import Testing

// The checks themselves are in Checks.swift, which the program in EmbeddedTests
// shares.
@Test(arguments: checks.indices)
func check(_ index: Int) {
  var expectations = Expectations()
  checks[index].run(&expectations)
  #expect(expectations.failures == [], "\(checks[index].name)")
}

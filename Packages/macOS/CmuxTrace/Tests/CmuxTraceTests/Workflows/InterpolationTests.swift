import Testing
@testable import CmuxTrace

@Suite("Interpolation and conditions")
struct InterpolationTests {
    private func context(variables: [String: String] = ["name": "alex", "ticket": "API-42"]) -> InterpolationContext {
        InterpolationContext(workspace: "/runs/abc", variables: variables, blockOutputs: ["design-1": "the design doc", "build-2": "", "a.b": "dotted"])
    }

    @Test func referencesResolve() {
        let context = context()
        #expect(context.interpolate("cd ${workspace} && ls") == "cd /runs/abc && ls")
        #expect(context.interpolate("Hi ${vars.name}, ticket ${vars.ticket}") == "Hi alex, ticket API-42")
        #expect(context.interpolate("Use: ${blocks.design-1.output}") == "Use: the design doc")
        #expect(context.interpolate("[${blocks.build-2.output}] ${blocks.a.b.output}") == "[] dotted")
        #expect(context.interpolate("${vars.name} @ ${workspace} -> ${blocks.design-1.output}") == "alex @ /runs/abc -> the design doc")
        #expect(context.interpolate("${ vars.name }") == "alex")
    }

    @Test func missingKnownReferencesBecomeEmptyAndUnknownOnesStay() {
        let context = context()
        #expect(context.interpolate("a${vars.missing}b${blocks.nope.output}c") == "abc")
        #expect(context.interpolate("keep ${bogus} and ${vars.name}") == "keep ${bogus} and alex")
        #expect(context.interpolate("echo ${name} ${HOME}") == "echo ${name} ${HOME}")
        #expect(context.interpolate("${} ${a${b} $ {x}") == "${} ${a${b} $ {x}")
        #expect(context.interpolate("${blocks..output} ${blocks.x\ny.output}") == "${blocks..output} ${blocks.x\ny.output}")
    }

    @Test func bareVariablesOnlyWhenAsked() {
        let context = context()
        #expect(context.interpolate("Lead: ${name}, ticket ${ticket}", resolvesBareVariables: true) == "Lead: alex, ticket API-42")
        #expect(context.interpolate("keep ${HOME} and ${name}", resolvesBareVariables: true) == "keep ${HOME} and alex")
    }

    @Test func valuesAreNeverReinterpolated() {
        let context = context(variables: ["a": "${vars.b}", "b": "SHOULD_NOT_APPEAR"])
        #expect(context.interpolate("${vars.a}") == "${vars.b}")
    }

    @Test func textWithoutReferencesIsUnchanged() {
        var generator = SeededGenerator(seed: 7)
        let alphabet = Array("ab $}{\n😀é\\\"")
        for _ in 0..<200 {
            let text = String((0..<Int.random(in: 0...40, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! })
            guard !text.contains("${") else { continue }
            #expect(context().interpolate(text) == text)
        }
    }

    @Test func referencedVariablesAreListedOnce() {
        let context = context()
        #expect(context.referencedVariables(in: "${vars.a} ${ vars.b } ${vars.a} ${workspace} ${x ${vars.c}") == ["a", "b", "c"])
        #expect(context.referencedVariables(in: "plain ${workspace} ${blocks.x.output}").isEmpty)
    }

    @Test func conditions() {
        let context = context(variables: ["status": "done", "count": "5", "text": "all good LGTM", "flag": "true", "off": "false", "empty": ""])
        #expect(context.evaluateCondition("${vars.status} == done"))
        #expect(!context.evaluateCondition("${vars.status} == pending"))
        #expect(context.evaluateCondition("${vars.status} != pending"))
        #expect(context.evaluateCondition("${vars.status} == \"done\""))
        #expect(context.evaluateCondition("${vars.status} == 'done'"))
        #expect(context.evaluateCondition("${vars.text} contains LGTM"))
        #expect(context.evaluateCondition("${vars.text} !contains REJECT"))
        #expect(!context.evaluateCondition("${vars.text} contains REJECT"))
        #expect(context.evaluateCondition("${vars.count} > 3"))
        #expect(!context.evaluateCondition("${vars.count} < 3"))
        #expect(context.evaluateCondition("${vars.count} >= 5"))
        #expect(!context.evaluateCondition("${vars.count} <= 4"))
        #expect(context.evaluateCondition("${vars.count} == 5"))
        #expect(context.evaluateCondition("0x10 > 15"))
        #expect(context.evaluateCondition(" > 0") == false)
        #expect(context.evaluateCondition("${vars.flag}"))
        #expect(!context.evaluateCondition("${vars.off}"))
        #expect(!context.evaluateCondition("${vars.empty}"))
        #expect(!context.evaluateCondition("${vars.missing}"))
        #expect(!context.evaluateCondition(" NO "))
        #expect(context.evaluateCondition("garbage with no operator"))
        #expect(context.evaluateCondition("${vars.count} ~= 5"))
        #expect(!context.evaluateCondition("${vars.status} > 3"))
        #expect(!context.evaluateCondition("${vars.count} > notanumber"))
    }

    @Test func operatorsAreTriedInAFixedOrder() {
        let context = context()
        #expect(!context.evaluateCondition("a contains b == a contains b"))
        #expect(!context.evaluateCondition("x != y !contains y"))
    }
}

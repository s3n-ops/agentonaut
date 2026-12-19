---
name: code-quality
description: "Review code for correctness and complexity. Judges whether a change makes the code easier or harder to understand and change: interface depth, information hiding, error design, obviousness, justifiability, and code volume. Language-agnostic. Flags real problems only. No style nitpicks without a concrete reason."
allowed-tools: Read, Grep, Glob, Bash(git status:*), Bash(git diff:*), Bash(git log:*), Bash(git show:*), Bash(git merge-base:*), Bash(git symbolic-ref:*), Bash(which:*), Bash(find:*)
---

# Code Quality Review

Review the current diff or the files named by the user. Produce findings only. Do not fix unless explicitly asked.

The review answers two questions:

1. Does the code do what it should, and does it do it correctly?
2. Does it make the system easier or harder to understand and change?

## The measure

Apart from correctness, every finding is about complexity: anything that makes code hard to understand or hard to change. Complexity shows in three symptoms, from most to least severe:

- **Hidden effects**: it is not obvious which code must change, or what a change might break. This is the worst symptom, because nobody knows the problem is there until something breaks
- **Spread**: a simple change needs edits in many places
- **Load**: a reader must hold many details in mind to work safely

Complexity has two causes. **Dependencies**: a piece of code cannot be understood or changed in isolation. **Obscurity**: important information is not obvious from the code. Every check below finds one of the two.

A finding that is neither a defect nor causes one of the three symptoms is a style preference and is not reported.

Complexity accumulates in small steps, each of which looks harmless. Working code is therefore not enough. A change that works but leaves the design worse is a finding. Modified code should read as if the design had anticipated the change from the start, not as if the change was bolted on.

## Process

### 1. Scope

- Files named by the user: review them as they stand
- Diff: `git diff --staged` or `git diff HEAD`
- Branch: `git diff <base>...HEAD`, where `<base>` is the default branch from `git symbolic-ref --short refs/remotes/origin/HEAD`, else `main`

### 2. Context

A diff shows what changed, not what it affects. Build the context before judging:

- **Intent**: read the user's request and the commit messages. Flag a diff that does not do what its messages claim, or does more.
- **Standards**, in order of precedence: the project's documented standards (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md` and similar), then the design the existing code consistently follows, then this skill. A documented standard that endorses something this skill would flag wins.
- **Dependents**: for every interface the change adds or alters (a signature, a return value, a side effect, an error, a file format, a config key, an environment variable, a command-line flag), find its callers and counterparts with `grep`. Complexity lives in dependencies, and most dependencies are outside the diff.
- **Before state**: for diff and branch reviews, read the changed files as they were before (`git show <base>:<path>`). The change is judged by what it does to the design, not only by how the result looks.

### 3. Static analysis

Run the tooling that is present before the manual review. Do not install anything.

- Look for project config files (`Justfile`, `Makefile`, `.pre-commit-config.yaml`, `*.toml`) and targets named `lint`, `vet`, `check`, or `analyze`
- Probe for linters and static analyzers with `which <tool>`
- Run each available tool on the affected files only. Run tools requiring full-project context on the entire repository
- Suppress findings the project has explicitly silenced (inline ignore directives, per-file exclusions)
- If a tool fails due to environment or configuration issues, note the failure briefly and continue

Record which tools ran and which were absent. Both go into the coverage line of the report.

### 4. Correctness

- Logic errors: wrong conditions, off-by-one, incorrect operator precedence
- Race conditions and TOCTOU (time-of-check to time-of-use) windows
- Error paths that silently swallow failures
- Incorrect assumptions about external state (process lifetime, filesystem, network)
- File operations without proper error handling
- Callers that the change breaks: a dependent found in step 2 that still relies on the old behavior
- Tests that pass vacuously (always-true assertions, wrong polarity)

### 5. Design

Start with the interfaces, because that is where complexity becomes visible to everyone else. For each module the change adds or alters (function, file, command, config section, service):

1. State in one sentence what it does for its caller.
2. List what a caller must know to use it correctly: parameters, results, side effects, ordering constraints, error cases, assumptions.
3. Name what it hides: the decisions a caller never needs to know about.
4. For a change: compare with the before state. Did what callers must know grow? Did a hidden decision become visible?

If the sentence in step 1 does not come, the list in step 2 is about as long as the implementation, or the list in step 3 is empty, that is a finding.

Then use the checks below to locate and name the problem. They are detection aids. A match is a finding only if it causes one of the three symptoms.

#### Interface depth

A module earns its interface when it provides much behavior behind it. The test: can a reader understand the call site without opening the definition? Flag:

- An interface nearly as complex as the behavior behind it
- A function or wrapper that forwards its arguments to another with a similar signature and adds no information
- Adjacent layers that offer the same abstraction, so the upper one only forwards
- A function extracted for a single call site that the reader must open to understand the call site
- An interface with one implementation and no second one in sight
- Complexity pushed up to callers: options, flags or error cases the module could resolve itself with a sensible default
- Functions split so far that neither can be understood without the other, or merged so far that one does unrelated things

An interface may be somewhat general where that makes it simpler and lets it serve its callers with less code. This never justifies options or features no caller needs.

#### Information hiding

Each design decision (a file format, a data layout, an algorithm, an external tool's quirks) should live in one module. Flag:

- A decision visible in more than one module, so changing it means changing all of them
- Logic duplicated in places that must change together. Keep copies that only look alike and may diverge. Recurrence alone does not justify an abstraction. If code needs a workaround to fit a shared abstraction, the duplication is the better choice
- Code split by execution order (read, then process, then write) when the parts share knowledge. Split by what each part knows instead
- A value passed through layers that do not use it
- General-purpose code mixed with code for one specific use
- Implementation details that leak into an interface or its documentation

#### Error design

Every error case is part of an interface and adds to its complexity. Flag:

- Error cases the design could avoid entirely, for example by defining the operation so that the special case is normal behavior
- Errors raised deep inside that every caller must handle, when one place could handle them
- Checks for internal states that cannot occur

At boundaries (user input, files, network, external tools) errors are handled explicitly and never swallowed. That handling is never a finding for removal.

#### Testability

A module with a small interface and hidden decisions is testable through that interface. Flag:

- Logic entangled with I/O: time, randomness, or external processes that make unit tests impossible
- Hard-wired dependencies that could be passed in (fixed paths instead of configurable ones)
- Tests that reach into implementation details instead of the interface, so a refactoring breaks them
- Missing or vacuous assertions in tests

#### Obviousness

A reader should understand code on first reading. What counts as obvious follows the conventions of the codebase first, then the idioms of the language and ecosystem. Flag:

- Names that are vague, too generic for what they hold, or that need the surrounding code to make sense
- A name or interface that cannot be described in one short sentence. A thing that is hard to name is usually a design problem, not a naming problem
- The same problem solved in two different ways without reason, or mixed naming conventions in one scope
- An abstraction at a different level than its neighbors in the same file
- Comments that restate the code
- A non-obvious interface without a comment that states what it does and what a caller must know. Comments carry what the code cannot: intent, units, invariants, reasons

Flag idiom deviations only when a better idiomatic alternative concretely exists and the deviation adds load.

### 6. Justifiability

Every deviation from the standard (a lower-level primitive where a higher-level abstraction exists, a workaround, an unusual structure) must have a defensible reason. If none is apparent from context or a comment, flag it.

This is the most important check: a change that cannot be explained concisely is a change that should not exist.

### 7. Code volume

Less code is the goal when it lowers complexity, not at any price. Priority, in this order:

1. Behavior stays identical. No lost features, no changed edge cases.
2. The code stays readable and correct.
3. Fewer lines.

Line count only breaks ties. The underlying measure is load.

Remove:

- Dead code: variables assigned but never read, imports never used, output captured but never checked
- Redundant steps: the same value computed or the same condition checked more than once
- Configuration options that only ever take one value

Keep or add, even when it costs lines:

- Explicit error handling at boundaries
- Named intermediate values that explain intent
- Comments that carry information the code cannot
- Tests for behavior that has broken before or is easy to break
- Handling of real edge cases

Every finding states its trade. A removal names the behavior it preserves. An addition names what it buys.

### 8. Reversal check

Check the branch history for reversals:

- List commits with `git log --oneline`
- Scan for lines or blocks that were changed in one commit and changed back in a later commit
- Trace individual files with `git diff <earlier>..<later> -- <file>`

Flag any reversal as a finding. State which commits are involved and what the line looked like at each point. Classify it as an undo (a change was reverted entirely) or an oscillation (a line changed direction more than once). The fix is to squash the reversal out of the history before merging, or to decide once and commit to it.

Do not flag intentional reverts where the commit message clearly says "revert X".

### 9. Verify

Before reporting, try to refute each finding:

- Is there a reason in the context, a comment or the commit message?
- Does a caller found in step 2 need it this way?
- Does a project convention endorse it?
- Is it wrong only in theory but harmless in the actual context?

Report only what survives. Then merge findings with one root cause: a leaked decision that shows up in five places is one finding with five locations, not five findings.

## How to report

1. **Verdict**: one sentence. Is the change correct? Does it raise, lower or keep the complexity of the system, and why?
2. **Coverage**: one line. Files and commits reviewed, dependents read, tools run, tools absent.
3. **Findings**, from most to least severe: defects, then hidden effects, then spread, then load. For each:
   - Location: file and line, all locations if one root cause
   - What is wrong and why, in one or two sentences
   - The defect or the symptom it causes
   - Evidence: tool output, a concrete input traced through the code, or reasoning only
   - The trade and the concrete alternative
4. **Static analysis**: tool findings grouped by tool.

Omit empty parts. If there are no findings, say so in one sentence after the verdict.

## What not to flag

- Style preferences that are neither a defect nor cause one of the three symptoms
- Naming that follows the project's existing convention even if you would choose differently
- Missing comments on obvious code
- Anything that is wrong only in theory but harmless in the actual context

## Intellectual honesty

If the user pushes back on a finding, re-evaluate it on the merits. If their argument is correct, say so and withdraw the finding. If their argument is wrong or unsupported, hold the position and explain why. Do not withdraw findings under social pressure alone.

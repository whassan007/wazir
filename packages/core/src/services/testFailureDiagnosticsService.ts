export type TestFailureCategory =
  | 'application_regression'
  | 'incorrect_test_assertion'
  | 'flaky_browser_timing'
  | 'selector_instability'
  | 'missing_browser_dependency'
  | 'environment_configuration'
  | 'test_data_problem'
  | 'network_failure'
  | 'model_generated_defect';

export type FailureAttribution = 'infrastructure_failure' | 'model_attributable_defect';

export type Reproducibility = 'deterministic' | 'intermittent';

export interface ParsedTestFailure {
  runner: 'vitest' | 'playwright';
  project?: string;
  specFile: string;
  testName: string;
  browserOrRuntime: string;
  assertionDiff?: string;
  stackTrace: string;
  artifactPaths: string[];
  rawMessage: string;
  isSecurityTest?: boolean;
}

export interface DiagnosedTestFailure extends ParsedTestFailure {
  category: TestFailureCategory;
  attribution: FailureAttribution;
  reproducibility: Reproducibility;
  reproductionAttempts: number;
  allowSecurityWeakening: false;
}

const INFRASTRUCTURE_CATEGORIES: ReadonlySet<TestFailureCategory> = new Set([
  'missing_browser_dependency',
  'environment_configuration',
  'network_failure',
  'flaky_browser_timing',
]);

/**
 * Parses Vitest failure output into structured failure records.
 */
export function parseVitestFailures(output: string, project?: string): ParsedTestFailure[] {
  const failures: ParsedTestFailure[] = [];
  const failBlockRegex = /FAIL\s+([^\s]+\.(?:test|spec)\.[jt]sx?)\s*>\s*(.+)/g;
  let match: RegExpExecArray | null;

  while ((match = failBlockRegex.exec(output)) !== null) {
    const specFile = match[1]!.trim();
    const testName = match[2]!.trim();
    const startIdx = match.index;
    const nextFailIdx = output.indexOf('FAIL ', startIdx + 5);
    const block = nextFailIdx === -1 ? output.slice(startIdx) : output.slice(startIdx, nextFailIdx);

    const diffMatch = /(Expected:[\s\S]*?Received:[^\n]*)/i.exec(block);
    const stackLines = block
      .split(/\r?\n/)
      .filter((l) => l.trim().startsWith('at '))
      .join('\n');

    failures.push({
      runner: 'vitest',
      project,
      specFile,
      testName,
      browserOrRuntime: 'node',
      assertionDiff: diffMatch ? diffMatch[1]!.trim() : undefined,
      stackTrace: stackLines,
      artifactPaths: [],
      rawMessage: block.trim(),
      isSecurityTest: /security|auth|csrf|xss|injection|permission|access.?control/i.test(
        `${specFile} ${testName}`,
      ),
    });
  }

  return failures;
}

/**
 * Parses Playwright failure output into structured failure records.
 */
export function parsePlaywrightFailures(output: string, project?: string): ParsedTestFailure[] {
  const failures: ParsedTestFailure[] = [];
  const pwHeaderRegex = /\d+\)\s+\[([^\]]+)\]\s+›\s+([^\s:]+:\d+:\d+)\s+›\s+(.+)/g;
  let match: RegExpExecArray | null;

  while ((match = pwHeaderRegex.exec(output)) !== null) {
    const browserOrRuntime = match[1]!.trim();
    const specFile = match[2]!.split(':')[0]!.trim();
    const testName = match[3]!.trim();
    const startIdx = match.index;
    const nextIdx = output.indexOf('\n  ', startIdx + 1000);
    const block = nextIdx === -1 ? output.slice(startIdx) : output.slice(startIdx, nextIdx);

    const diffMatch = /(Expected[\s\S]*?Received[^\n]*)/i.exec(block);
    const stackLines = block
      .split(/\r?\n/)
      .filter((l) => l.trim().startsWith('at '))
      .join('\n');

    const artifactPaths: string[] = [];
    const artifactRegex = /(?:trace|screenshot|video|attachment):\s*([^\s\n]+)/gi;
    let artMatch: RegExpExecArray | null;
    while ((artMatch = artifactRegex.exec(block)) !== null) {
      artifactPaths.push(artMatch[1]!.trim());
    }

    failures.push({
      runner: 'playwright',
      project,
      specFile,
      testName,
      browserOrRuntime,
      assertionDiff: diffMatch ? diffMatch[1]!.trim() : undefined,
      stackTrace: stackLines,
      artifactPaths,
      rawMessage: block.trim(),
      isSecurityTest: /security|auth|csrf|xss|injection|permission|access.?control/i.test(
        `${specFile} ${testName}`,
      ),
    });
  }

  return failures;
}

/**
 * Classifies a parsed test failure into one of the 9 canonical categories.
 */
export function classifyTestFailure(failure: ParsedTestFailure): TestFailureCategory {
  const text = `${failure.rawMessage}\n${failure.stackTrace}\n${failure.assertionDiff ?? ''}`;

  if (/Executable doesn't exist|browserType\.launch|Failed to launch|playwright install/i.test(text)) {
    return 'missing_browser_dependency';
  }
  if (/ECONNREFUSED|ENOTFOUND|ERR_CONNECTION_REFUSED|ETIMEDOUT|network error|net::ERR_/i.test(text)) {
    return 'network_failure';
  }
  if (/ENOENT|EACCES|Missing env|environment variable|NODE_ENV|PORT.*in use|EADDRINUSE/i.test(text)) {
    return 'environment_configuration';
  }
  if (/strict mode violation|locator\(|waiting for selector|getByRole|getByTestId.*not found/i.test(text)) {
    return 'selector_instability';
  }
  if (/seed|fixture|test data|unique constraint|duplicate key|null value in column/i.test(text)) {
    return 'test_data_problem';
  }
  if (/Timeout.*exceeded|waiting for.*to be visible|navigation.*timeout/i.test(text) && !failure.assertionDiff) {
    return 'flaky_browser_timing';
  }
  if (/incorrect test|outdated snapshot|stale expectation/i.test(text)) {
    return 'incorrect_test_assertion';
  }
  if (/generated by|model_generated|SyntaxError|ReferenceError|TypeError: Cannot read properties of undefined/i.test(text)) {
    return 'model_generated_defect';
  }
  return 'application_regression';
}

export function getFailureAttribution(category: TestFailureCategory): FailureAttribution {
  return INFRASTRUCTURE_CATEGORIES.has(category)
    ? 'infrastructure_failure'
    : 'model_attributable_defect';
}

export class TestFailureDiagnosticsService {
  /**
   * Diagnoses a failure and optionally runs bounded reproduction to distinguish
   * deterministic vs intermittent failures.
   * Never auto-labels assertion failures as flaky and never allows weakening security tests.
   */
  async diagnose(
    failure: ParsedTestFailure,
    reproduceFn?: (failure: ParsedTestFailure) => Promise<boolean>,
    maxReproductionAttempts = 2,
  ): Promise<DiagnosedTestFailure> {
    const category = classifyTestFailure(failure);
    const attribution = getFailureAttribution(category);
    const boundedAttempts = Math.min(Math.max(maxReproductionAttempts, 0), 3);

    let reproducibility: Reproducibility = 'deterministic';
    let attemptsUsed = 0;

    // Never auto-label assertion failures as flaky
    const hasAssertionDiff = Boolean(failure.assertionDiff && failure.assertionDiff.trim().length > 0);
    if (!hasAssertionDiff && reproduceFn && boundedAttempts > 0) {
      let passedOnce = false;
      for (let i = 0; i < boundedAttempts; i++) {
        attemptsUsed += 1;
        const passed = await reproduceFn(failure);
        if (passed) {
          passedOnce = true;
          break;
        }
      }
      if (passedOnce) {
        reproducibility = 'intermittent';
      }
    }

    return {
      ...failure,
      category,
      attribution,
      reproducibility,
      reproductionAttempts: attemptsUsed,
      allowSecurityWeakening: false,
    };
  }
}

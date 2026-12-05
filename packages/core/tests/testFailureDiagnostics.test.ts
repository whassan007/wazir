import { describe, expect, it } from 'vitest';
import {
  classifyTestFailure,
  getFailureAttribution,
  parsePlaywrightFailures,
  parseVitestFailures,
  TestFailureDiagnosticsService,
} from '../src/services/testFailureDiagnosticsService.js';

describe('TestFailureDiagnosticsService', () => {
  it('parses Vitest failures with assertion diff and stack trace', () => {
    const output = `
 FAIL  tests/auth.test.ts > rejects invalid token
AssertionError: expected 200 to be 401
Expected: 401
Received: 200
    at tests/auth.test.ts:14:12
`;
    const parsed = parseVitestFailures(output, 'core');
    expect(parsed).toHaveLength(1);
    expect(parsed[0]!.runner).toBe('vitest');
    expect(parsed[0]!.specFile).toBe('tests/auth.test.ts');
    expect(parsed[0]!.testName).toBe('rejects invalid token');
    expect(parsed[0]!.assertionDiff).toContain('Expected: 401');
    expect(parsed[0]!.isSecurityTest).toBe(true);
  });

  it('parses Playwright failures with browser and artifact paths', () => {
    const output = `
  1) [chromium] › e2e/login.spec.ts:10:5 › logs in user
    Error: locator('[data-testid="submit"]') not found
    trace: test-results/login/trace.zip
    at e2e/login.spec.ts:12:7
`;
    const parsed = parsePlaywrightFailures(output, 'web');
    expect(parsed).toHaveLength(1);
    expect(parsed[0]!.runner).toBe('playwright');
    expect(parsed[0]!.browserOrRuntime).toBe('chromium');
    expect(parsed[0]!.artifactPaths).toContain('test-results/login/trace.zip');
  });

  it('classifies into 9 distinct categories and separates infrastructure vs model defects', () => {
    const base = {
      runner: 'playwright' as const,
      specFile: 'e2e/app.spec.ts',
      testName: 'test',
      browserOrRuntime: 'chromium',
      stackTrace: '',
      artifactPaths: [],
    };

    expect(classifyTestFailure({ ...base, rawMessage: "Executable doesn't exist at /ms-playwright" })).toBe('missing_browser_dependency');
    expect(classifyTestFailure({ ...base, rawMessage: 'ECONNREFUSED 127.0.0.1:3000' })).toBe('network_failure');
    expect(classifyTestFailure({ ...base, rawMessage: 'Missing env variable DATABASE_URL' })).toBe('environment_configuration');
    expect(classifyTestFailure({ ...base, rawMessage: 'strict mode violation: locator resolved to 2 elements' })).toBe('selector_instability');
    expect(classifyTestFailure({ ...base, rawMessage: 'duplicate key value violates unique constraint' })).toBe('test_data_problem');
    expect(classifyTestFailure({ ...base, rawMessage: 'Timeout 30000ms exceeded waiting for element to be visible' })).toBe('flaky_browser_timing');
    expect(classifyTestFailure({ ...base, rawMessage: 'outdated snapshot in test' })).toBe('incorrect_test_assertion');
    expect(classifyTestFailure({ ...base, rawMessage: 'SyntaxError: Unexpected token' })).toBe('model_generated_defect');
    expect(classifyTestFailure({ ...base, rawMessage: 'Expected 5, received 4' })).toBe('application_regression');

    expect(getFailureAttribution('missing_browser_dependency')).toBe('infrastructure_failure');
    expect(getFailureAttribution('application_regression')).toBe('model_attributable_defect');
  });

  it('never auto-labels assertion failures as flaky and never weakens security tests', async () => {
    const service = new TestFailureDiagnosticsService();
    const diagnosed = await service.diagnose(
      {
        runner: 'vitest',
        specFile: 'tests/security.test.ts',
        testName: 'blocks unauthorized access',
        browserOrRuntime: 'node',
        assertionDiff: 'Expected: 403\nReceived: 200',
        stackTrace: '',
        artifactPaths: [],
        rawMessage: 'Expected 403 Received 200',
        isSecurityTest: true,
      },
      async () => true,
      2,
    );

    expect(diagnosed.reproducibility).toBe('deterministic');
    expect(diagnosed.reproductionAttempts).toBe(0);
    expect(diagnosed.allowSecurityWeakening).toBe(false);
  });
});

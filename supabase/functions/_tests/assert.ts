// Gene - Dec, 25, 2026: zero-dependency assertion helpers for offline Deno unit tests

export function assert(condition: unknown, message = 'Assertion failed'): asserts condition {
  if (!condition) {
    throw new Error(message);
  }
}

export function assertEquals<T>(
  actual: T,
  expected: T,
  message?: string,
): void {
  const aJson = JSON.stringify(actual);
  const eJson = JSON.stringify(expected);
  if (!Object.is(actual, expected) && aJson !== eJson) {
    throw new Error(
      message ?? `Expected ${eJson}, got ${aJson}`,
    );
  }
}

export function assertAlmostEquals(
  actual: number,
  expected: number,
  tolerance = 1e-6,
  message?: string,
): void {
  if (!Number.isFinite(actual) || Math.abs(actual - expected) > tolerance) {
    throw new Error(
      message ?? `Expected ${actual} to be within ${tolerance} of ${expected}`,
    );
  }
}

export function assertThrows(
  fn: () => unknown,
  messageIncludes?: string,
): void {
  let threw = false;
  try {
    fn();
  } catch (err) {
    threw = true;
    if (messageIncludes) {
      const msg = err instanceof Error ? err.message : String(err);
      if (!msg.includes(messageIncludes)) {
        throw new Error(
          `Expected thrown error to include "${messageIncludes}", got "${msg}"`,
        );
      }
    }
  }
  if (!threw) {
    throw new Error('Expected function to throw, but it succeeded.');
  }
}

export async function assertRejects(
  fn: () => Promise<unknown>,
  messageIncludes?: string,
): Promise<void> {
  let threw = false;
  try {
    await fn();
  } catch (err) {
    threw = true;
    if (messageIncludes) {
      const msg = err instanceof Error ? err.message : String(err);
      if (!msg.includes(messageIncludes)) {
        throw new Error(
          `Expected rejected error to include "${messageIncludes}", got "${msg}"`,
        );
      }
    }
  }
  if (!threw) {
    throw new Error('Expected async function to reject, but it resolved.');
  }
}

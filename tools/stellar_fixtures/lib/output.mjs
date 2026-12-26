// Deterministic fixture writing with a --check mode that fails on any drift.
import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';

export const GENERATOR = {
  name: 'owllet-stellar-fixtures',
  sdk: '@stellar/stellar-sdk@17.5.0',
};

export function serialize(value) {
  return JSON.stringify(value, (_, v) => (typeof v === 'bigint' ? v.toString() : v), 2) + '\n';
}

export class FixtureWriter {
  constructor({ check, workspaceRoot }) {
    this.check = check;
    this.workspaceRoot = workspaceRoot;
    this.written = [];
    this.drift = [];
  }

  /** Writes the same document to each target directory (relative to the workspace root). */
  write(targets, fileName, document) {
    const body = serialize({ generator: GENERATOR, ...document });
    for (const target of targets) {
      const path = join(this.workspaceRoot, target, fileName);
      const label = relative(this.workspaceRoot, path).replaceAll('\\', '/');
      if (this.check) {
        const current = existsSync(path) ? readFileSync(path, 'utf8') : null;
        if (current !== body) this.drift.push(label);
      } else {
        mkdirSync(dirname(path), { recursive: true });
        writeFileSync(path, body);
      }
      this.written.push(label);
    }
  }
}

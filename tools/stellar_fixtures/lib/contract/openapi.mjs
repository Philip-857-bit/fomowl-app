// Loads Shared_Contract v1 and compiles request and response schemas with Ajv (JSON Schema 2020-12).
import { readFileSync } from 'node:fs';
import Ajv2020 from 'ajv/dist/2020.js';
import addFormats from 'ajv-formats';
import { parse } from 'yaml';

const DOC_ID = 'stellar-openapi';
const escapePointer = (segment) => segment.replaceAll('~', '~0').replaceAll('/', '~1');

export class OpenApiContract {
  constructor(path) {
    this.doc = parse(readFileSync(path, 'utf8'));
    if (this.doc.openapi !== '3.1.0') throw new Error(`Expected OpenAPI 3.1.0, found ${this.doc.openapi}`);
    this.ajv = new Ajv2020({ strict: false, allErrors: true, validateSchema: false });
    addFormats(this.ajv);
    this.ajv.addSchema(this.doc, DOC_ID);
    this.validators = new Map();
    this.operations = this.indexOperations();
  }

  indexOperations() {
    const operations = new Map();
    for (const [path, item] of Object.entries(this.doc.paths)) {
      for (const [method, operation] of Object.entries(item)) {
        operations.set(operation.operationId, { path, method, operation });
      }
    }
    return operations;
  }

  operation(operationId) {
    const entry = this.operations.get(operationId);
    if (!entry) throw new Error(`Unknown operationId ${operationId}`);
    return entry;
  }

  validatorFor(pointer) {
    if (!this.validators.has(pointer)) {
      this.validators.set(pointer, this.ajv.compile({ $ref: `${DOC_ID}#${pointer}` }));
    }
    return this.validators.get(pointer);
  }

  /** Returns { validate, headers } for a declared response, or null when the status is not declared. */
  response(operationId, status) {
    const { path, method, operation } = this.operation(operationId);
    const declared = operation.responses[String(status)];
    if (!declared) return null;
    let pointer = `/paths/${escapePointer(path)}/${method}/responses/${status}`;
    let response = declared;
    if (declared.$ref) {
      pointer = declared.$ref.slice(1);
      response = this.resolve(declared.$ref);
    }
    const headers = Object.entries(response.headers ?? {}).map(([name, header]) => [
      name,
      header.$ref ? this.resolve(header.$ref) : header,
    ]);
    return {
      validate: this.validatorFor(`${pointer}/content/application~1json/schema`),
      headers,
    };
  }

  request(operationId) {
    const { path, method, operation } = this.operation(operationId);
    if (!operation.requestBody) return null;
    return this.validatorFor(`/paths/${escapePointer(path)}/${method}/requestBody/content/application~1json/schema`);
  }

  resolve(ref) {
    return ref
      .slice(2)
      .split('/')
      .reduce((node, segment) => node[segment.replaceAll('~1', '/').replaceAll('~0', '~')], this.doc);
  }

  /** Validates a header value against its declared schema with the same Ajv instance. */
  headerErrors(headers, actual) {
    const errors = [];
    for (const [name, header] of headers) {
      const value = actual?.[name];
      if (value === undefined) {
        if (header.required) errors.push(`missing required header ${name}`);
        continue;
      }
      const valid = this.ajv.validate(header.schema, Number.isNaN(Number(value)) ? value : Number(value));
      if (!valid) errors.push(`header ${name}=${value} violates its schema`);
    }
    return errors;
  }
}

export function formatAjvErrors(errors) {
  return (errors ?? []).map((error) => `${error.instancePath || '/'} ${error.message}`);
}

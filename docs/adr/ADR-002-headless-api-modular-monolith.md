# ADR-002: Headless Next.js REST API and Modular Monolith Boundaries

- **Status:** Accepted
- **Date:** 2026-11-24

## Context

The platform requires strict TypeScript REST API route handlers alongside decoupled asynchronous Node.js background workers (SQS consumers, AST indexing, static analysis, and AI reviews).

## Decision

Operate Next.js (`output: 'standalone'`) as a headless REST API structured as a modular monolith with explicit `domain/`, `application/`, and `infrastructure/` boundaries under `src/modules/*`. Long-running workloads execute exclusively in independent Node.js worker entrypoints, never inside HTTP route handlers.

## Consequences

- Predictable module ownership and testable domain logic independent of HTTP transport.
- Zero long-running compute inside request/response lifecycles.

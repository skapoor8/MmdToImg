import { defineConfig } from 'vitest/config'

export default defineConfig({
  test: {
    include: ['**/*.spec.ts'],
    testTimeout: 120_000,
    hookTimeout: 30_000,
    sequence: {
      concurrent: false,
      hooks: 'stack',
    },
  },
})

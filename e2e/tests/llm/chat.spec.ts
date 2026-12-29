import { test, expect } from '../../fixtures/authenticated';
import { urls } from '../../helpers/urls';
import { featureDisabled, disabledReason } from '../../helpers/features';
import { loginToApp, keycloakLogin } from '../../helpers/auth';
import { TEST_USERS } from '../../helpers/test-users';
import * as fs from 'fs';
import * as path from 'path';

const configPath = path.join(__dirname, '..', '..', 'e2e.config.json');
const config = fs.existsSync(configPath)
  ? JSON.parse(fs.readFileSync(configPath, 'utf-8'))
  : {};

// The tenant's default model (llm.model). `scripts/devbox e2e` exports it.
// CI's e2e steps have no private config to read it from, so there the test
// asks Open WebUI for the default it was deployed with (DEFAULT_MODELS, set
// from llm.model) and checks the UI selects it. A hardcoded fallback broke
// every PR that changed llm.model.
async function resolveExpectedModel(page: any): Promise<string> {
  if (process.env.E2E_LLM_MODEL) return process.env.E2E_LLM_MODEL;
  const res = await page.request.get(new URL('/api/config', urls.llm).toString());
  expect(res.ok(), `GET /api/config returned ${res.status()}`).toBeTruthy();
  const cfg = await res.json();
  const model = String(cfg.default_models ?? '').split(',')[0].trim();
  expect(model, 'Open WebUI has no default model (DEFAULT_MODELS is empty)').not.toBe('');
  return model;
}

async function checkLLMAvailable(page: any): Promise<boolean> {
  if (config.llmEnabled === false || featureDisabled('llm')) return false;
  const checkContext = await page.context().browser()!.newContext({ ignoreHTTPSErrors: true });
  const checkPage = await checkContext.newPage();
  const response = await checkPage.goto(urls.llm).catch(() => null);
  await checkPage.close();
  await checkContext.close();
  return !!response;
}


test.describe('LLM', () => {
  test.setTimeout(120_000);

  test('login and verify default model is selected', async ({ memberPage: page }) => {
    const isAvailable = await checkLLMAvailable(page);
    if (!isAvailable) {
      test.skip(true, 'LLM service not reachable');
    }

    await page.setViewportSize({ width: 1280, height: 1080 });
    await loginToApp(page, urls.llm, TEST_USERS.member.username, TEST_USERS.member.password);
    await page.waitForLoadState('load');

    // Open WebUI 0.14 redirects client-side from `/` to an auth landing page
    // that first shows "Get started" and only then reveals "Continue with SSO".
    // With an existing Keycloak session, SSO may bounce straight back to the
    // app. Wait for whichever state appears instead of racing the redirect.
    const getStartedBtn = page.locator('button:has-text("Get started")');
    const ssoBtn = page.locator('button:has-text("Continue with SSO")');
    const modelSelectorBtn = page.locator('#model-selector-model-button');
    for (let i = 0; i < 20; i++) {
      if (page.url().includes('auth.')) {
        await keycloakLogin(page, TEST_USERS.member.username, TEST_USERS.member.password);
        await page.waitForLoadState('load');
        break;
      }
      if (await getStartedBtn.isVisible().catch(() => false)) {
        await getStartedBtn.click();
        await page.waitForLoadState('load');
        await page.waitForTimeout(250);
        continue;
      }
      if (await ssoBtn.isVisible().catch(() => false)) {
        await ssoBtn.evaluate((el: HTMLElement) => el.click());
        await page.waitForLoadState('load');
        if (page.url().includes('auth.')) {
          // Keycloak either shows the login form or redirects straight back
          // when an SSO session already exists.
          const outcome = await Promise.race([
            page
              .locator('#passkey-login-btn, #username:visible, #mt-password, #try-another-way')
              .first()
              .waitFor({ state: 'attached', timeout: 10_000 })
              .then(() => 'form' as const),
            page
              .waitForURL((u) => !u.hostname.startsWith('auth.'), { timeout: 10_000 })
              .then(() => 'redirected' as const),
          ]).catch(() => 'timeout' as const);
          if (outcome === 'form') {
            await keycloakLogin(page, TEST_USERS.member.username, TEST_USERS.member.password);
            await page.waitForLoadState('load');
          }
        }
        break;
      }
      if (await modelSelectorBtn.isVisible().catch(() => false)) {
        break;
      }
      await page.waitForTimeout(500);
    }

    // Handle post-login dialogs if they appear:
    // - 0.11+: "What's New" release-notes modal — dismiss via its button.
    //   (Do NOT fall through to the generic li-click below: the release
    //   notes are full of commit links and clicking one navigates away,
    //   which is what broke this test on the 0.11 upgrade.)
    // - 0.9.x: model-selection onboarding dialog — pick the first model.
    const dialog = page.locator('div[role="dialog"][aria-modal="true"]');
    for (let i = 0; i < 20; i++) {
      if (await dialog.isVisible().catch(() => false)) {
        const whatsNewBtn = page.locator('button:has-text("Okay, Let\'s Go!")');
        if (await whatsNewBtn.isVisible({ timeout: 1000 }).catch(() => false)) {
          await whatsNewBtn.click().catch(() => {});
          await page.waitForTimeout(1000);
          break;
        }
        await page.locator('button:has-text("Select a model")').click().catch(() => {});
        await page.waitForTimeout(500);
        await page.locator('li').first().click({ timeout: 3000 }).catch(() => {});
        await page.waitForTimeout(500);
        await page.locator('button:has-text("Set as default")').click({ timeout: 2000 }).catch(() => {});
        await page.waitForTimeout(2000);
        break;
      }
      await page.waitForTimeout(500);
    }

    const expectedModel = await resolveExpectedModel(page);
    await expect(page.getByText(expectedModel).first()).toBeVisible({ timeout: 10_000 });
  });
});

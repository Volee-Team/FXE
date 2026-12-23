// Messages going to the wrong people, or with words nobody read back
// (audit 2026-12-23, W2, W17, A4, and the Unpaid audience). A message cannot
// be recalled, so what "Yes, send" sends must be what the recap shows.
import { test, expect } from "@playwright/test";
import { fakeServer, open, confirmClick, clinic, player, reg, gate, id } from "./fake-server.mjs";

const saved = [{ id: id(900), body: "Saved words B" }];
const ANN = player(1, "Ann", "Able"), BEA = player(2, "Bea", "Baker");
const C = clinic(50, { name: "Tuesday Clinic" });
const roster = { clinics_admin: [C], players: [ANN, BEA],
  registrations_admin: [reg(71, C, ANN), reg(72, C, BEA, "pool")] };

async function everyone(page) {
  await page.getByRole("tab", { name: "Players" }).click();
  await page.getByRole("button", { name: "Message everyone" }).click();
  return page.locator("dialog#messageeveryone");
}
async function clinicMessage(page) {
  await page.locator(`#clinic-${C.id}`).getByRole("button", { name: "Message", exact: true }).click();
  return page.locator("dialog#message");
}

test("Message everyone: a saved message chosen after the recap is read back before it goes", async ({ page }) => {
  const server = await fakeServer(page, { rpc: { admin_message_templates: saved, admin_everyone_count: 200, admin_message_everyone: 200 } });
  await open(page);
  const d = await everyone(page);
  await d.locator("#me-body").fill("Typed words A");
  await d.locator("#messageeveryone-send").click();
  await expect(d.locator("#messageeveryone-recap")).toContainText("To everyone (200 people):");
  await d.getByRole("button", { name: "Saved words B" }).click();
  await expect(d.locator("#messageeveryone-send")).toHaveText("Send");
  await confirmClick(d.locator("#messageeveryone-send"));
  await expect(d.locator("#messageeveryone-recap")).toContainText("Saved words B");
  expect(server.count("admin_message_everyone")).toBe(0);
  await confirmClick(d.locator("#messageeveryone-send"));
  await expect(d).toBeHidden();
  expect(server.last("admin_message_everyone")).toEqual({ p_audience: "everyone", p_body: "Saved words B" });
  await expect(page.locator("#players-msg")).toHaveText("Sent.");
});

test("Message everyone: an audience or words changed while the count loads are what the recap shows", async ({ page }) => {
  const slow = gate();
  const server = await fakeServer(page, { rpc: { admin_message_everyone: 1,
    admin_everyone_count: async ({ p_audience }) => { if (p_audience === "members") { await slow.opened; return 40; } return 200; } } });
  await open(page);
  const d = await everyone(page);
  await d.locator("#me-audience").selectOption("members");
  await d.locator("#me-body").fill("At 9");
  await d.locator("#messageeveryone-send").click();
  await d.locator("#me-audience").selectOption("everyone");
  await d.locator("#me-body").fill("At 10");
  slow.release();
  await expect(d.locator("#messageeveryone-recap")).toContainText("To everyone (200 people):\n\nAt 10");
  await confirmClick(d.locator("#messageeveryone-send"));
  await expect(d).toBeHidden();
  expect(server.last("admin_message_everyone")).toEqual({ p_audience: "everyone", p_body: "At 10" });
});

test("a send that finishes late never closes, or writes in, the message opened after it", async ({ page }) => {
  const slow = gate();
  await fakeServer(page, { tables: roster, rpc: { search_players: [ANN, BEA],
    admin_message_player: async () => { await slow.opened; return null; } } });
  await open(page);
  await page.getByRole("tab", { name: "Players" }).click();
  await page.getByRole("button", { name: "Message Ann" }).click();
  const d = page.locator("dialog#messageplayer");
  await d.locator("#mp-body").fill("For Ann");
  await d.locator("#messageplayer-send").click();
  await confirmClick(d.locator("#messageplayer-send"));
  await page.keyboard.press("Escape");
  await expect(d).toBeHidden();
  await page.getByRole("button", { name: "Message Bea" }).click();
  await d.locator("#mp-body").fill("For Bea");
  slow.release();
  await expect(d.locator("#messageplayer-send")).toBeEnabled();
  await expect(d).toBeVisible();
  await expect(d.locator("#mp-body")).toHaveValue("For Bea");
});

test("a clinic Message says how many it is for, reads a saved message back, and says Sent", async ({ page }) => {
  const server = await fakeServer(page, { tables: roster, rpc: { admin_message_templates: saved } });
  await open(page);
  const d = await clinicMessage(page);
  await d.locator("#m-audience").selectOption("response_needed");
  await d.locator("#m-body").fill("Please answer");
  await d.locator("#message-send").click();
  await expect(d.locator("#message-recap")).toContainText("To Response Needed (0 players):");
  await d.locator("#m-audience").selectOption("everyone");
  await d.locator("#message-send").click();
  await expect(d.locator("#message-recap")).toContainText("To Everyone (2 players):");
  await d.getByRole("button", { name: "Saved words B" }).click();
  await expect(d.locator("#message-send")).toHaveText("Send");
  await confirmClick(d.locator("#message-send"));
  await expect(d.locator("#message-recap")).toContainText("Saved words B");
  expect(server.count("send_clinic_message")).toBe(0);
  await confirmClick(d.locator("#message-send"));
  await expect(d).toBeHidden();
  expect(server.last("send_clinic_message")).toEqual({ p_clinic: C.id, p_audience: "everyone", p_body: "Saved words B" });
  await expect(page.locator("#msg")).toHaveText("Sent.");
});

test("Unpaid is offered only while Zelle is on", async ({ page }) => {
  const server = await fakeServer(page, { tables: roster });
  await open(page);
  let d = await clinicMessage(page);
  await expect(d.locator('#m-audience option[value="unpaid"]')).toBeDisabled();
  await expect(d.locator('#m-audience option[value="unpaid"]')).toHaveJSProperty("hidden", true);
  server.tables.app_settings = [{ key: "payments_enabled", value: "true" }, { key: "zelle_allowed", value: "true" }];
  await page.reload();
  d = await clinicMessage(page);
  await expect(d.locator('#m-audience option[value="unpaid"]')).toBeEnabled();
});

test("Remove on a saved message takes two clicks", async ({ page }) => {
  const server = await fakeServer(page, { tables: roster, rpc: { admin_message_templates: saved, admin_archive_message_template: true } });
  await open(page);
  const d = await clinicMessage(page);
  const remove = d.locator(".saved-row button.small");
  await remove.click();
  await expect(remove).toHaveText("Really remove?");
  expect(server.count("admin_archive_message_template")).toBe(0);
  await confirmClick(remove);
  await expect.poll(() => server.count("admin_archive_message_template")).toBe(1);
});

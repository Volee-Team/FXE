// Photos on a clinic's message, on Tara's page (Tara, 2026-11-23; the server's
// half is 20261202000001). The server here is a stand-in that holds each rule
// the page must live with: a photo goes on one message only, and an answer can
// be lost. What the real one does is tests/photos and clinic_photos.sql.
import { test, expect } from "@playwright/test";
import { fakeServer, open, confirmClick, clinic, player, reg, id } from "./fake-server.mjs";

const ANN = player(1, "Ann", "Able"), BEA = player(2, "Bea", "Baker");
const C = clinic(50, { name: "Tuesday Clinic" });
const roster = { clinics_admin: [C], players: [ANN, BEA], registrations_admin: [reg(71, C, ANN), reg(72, C, BEA)] };
const CORS = { "access-control-allow-origin": "*", "access-control-allow-headers": "*" };

// fake-server.mjs, and the two calls that carry photos. state.upload(n) and
// state.send(args) may return { status, body } to refuse, or "lost".
async function photoServer(page) {
  const server = await fakeServer(page, { tables: roster });
  const state = { uploads: [], sends: [], used: new Set(), upload: () => null, send: () => null };
  await page.route("**/functions/v1/clinic-photo-upload**", async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (req.method() === "OPTIONS") return route.fulfill({ status: 200, headers: CORS });
    const up = { clinic: url.searchParams.get("clinic_id"), bytes: req.postDataBuffer(), headers: req.headers(), method: req.method() };
    const n = state.uploads.push(up), a = await state.upload(n);
    if (a === "lost") return route.abort();
    if (a) return route.fulfill({ status: a.status, headers: CORS, json: a.body });
    up.path = `${up.clinic}/${n}.jpg`;
    return route.fulfill({ status: 200, headers: CORS, json: { path: up.path } });
  });
  await page.route("**/rest/v1/rpc/send_clinic_message", async (route) => {
    const req = route.request();
    if (req.method() === "OPTIONS") return route.fulfill({ status: 200, headers: CORS });
    const args = req.postDataJSON(), paths = args.p_photo_paths || [];
    const a = state.send(args);
    if (a && a !== "lost") return route.fulfill({ status: a.status, headers: CORS, json: a.body });
    if (paths.some((p) => state.used.has(p)))
      return route.fulfill({ status: 400, headers: CORS, json: { code: "P0001", message: "photo_in_use", details: null, hint: null } });
    paths.forEach((p) => state.used.add(p));
    state.sends.push(args);   // it went
    return a === "lost" ? route.abort() : route.fulfill({ status: 200, headers: CORS, json: { id: id(1) } });
  });
  await open(page);
  return { server, state };
}
async function messageDialog(page) {
  await page.locator(`#clinic-${C.id}`).getByRole("button", { name: "Message", exact: true }).click();
  return page.locator("dialog#message");
}
// A JPEG drawn here: left half red, right half blue; `noise` cannot be squeezed.
const jpeg = async (page, name, w = 640, h = 480, noise = false) => ({ name, mimeType: "image/jpeg",
  buffer: Buffer.from(await page.evaluate(([w, h, noise]) => {
    const c = Object.assign(document.createElement("canvas"), { width: w, height: h }), x = c.getContext("2d");
    x.fillStyle = "#f00"; x.fillRect(0, 0, w / 2, h); x.fillStyle = "#00f"; x.fillRect(w / 2, 0, w / 2, h);
    if (noise) {
      const d = x.createImageData(w, h);
      for (let i = 0; i < d.data.length; i++) d.data[i] = i % 4 === 3 ? 255 : Math.random() * 256;
      x.putImageData(d, 0, 0);
    }
    return c.toDataURL("image/jpeg", 0.95).split(",")[1];
  }, [w, h, noise]), "base64") });
// The same picture with a phone's "turn me" mark: EXIF orientation 6, a quarter
// turn clockwise to see it upright.
const sideways = (file) => {
  const exif = Buffer.from("ffe1002245786966000049492a00080000000100120103000100000006000000" + "00000000", "hex");
  return { ...file, buffer: Buffer.concat([file.buffer.subarray(0, 2), exif, file.buffer.subarray(2)]) };
};
const HEIC = { name: "IMG_1.HEIC", mimeType: "image/heic", buffer: Buffer.from("000000186674797068656963000000006d696631", "hex") };
// What arrived, as a browser sees it.
const look = (page, bytes) => page.evaluate(async (b64) => {
  const bmp = await createImageBitmap(await (await fetch(`data:image/jpeg;base64,${b64}`)).blob());
  const c = Object.assign(document.createElement("canvas"), { width: bmp.width, height: bmp.height }), x = c.getContext("2d");
  x.drawImage(bmp, 0, 0);
  const at = (px, py) => { const [r, , b] = x.getImageData(px, py, 1, 1).data; return r > 200 && b < 60 ? "red" : b > 200 && r < 60 ? "blue" : "other"; };
  return { w: bmp.width, h: bmp.height, top: at(bmp.width / 2, 5), bottom: at(bmp.width / 2, bmp.height - 5) };
}, bytes.toString("base64"));
const pick = (d, files) => d.locator("#m-photo-files").setInputFiles(files);
const thumbs = (d) => d.locator("#m-photo-list img");
const send = (d) => d.locator("#message-send");
const recap = (d) => d.locator("#message-recap");

test("photos are picked, seen, taken off, uploaded as JPEG with her session, and go with the message", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  const chooser = page.waitForEvent("filechooser");
  await d.getByRole("button", { name: "Add photos" }).click();
  const c = await chooser;
  expect(c.isMultiple()).toBe(true);
  await c.setFiles([await jpeg(page, "a.jpg"), await jpeg(page, "b.jpg"), await jpeg(page, "c.jpg")]);
  await expect(thumbs(d)).toHaveCount(3);
  await expect(thumbs(d).first()).toHaveAttribute("alt", "Photo from Tara");
  await pick(d, [await jpeg(page, "d.jpg")]);   // more, not instead
  await expect(thumbs(d)).toHaveCount(4);
  await d.locator("#m-photo-list").getByRole("button", { name: "Remove" }).nth(1).click();
  await expect(thumbs(d)).toHaveCount(3);
  await send(d).click();
  await expect(d.locator("#message-msg")).toHaveText("Write a message first.");
  await d.locator("#m-body").fill("Look at these");
  await send(d).click();
  await expect(recap(d)).toContainText("To Everyone (2 players):\n\nLook at these\n\nWith 3 photos.");
  expect(state.uploads).toHaveLength(0);   // nothing leaves before her yes
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.uploads).toHaveLength(3);
  for (const up of state.uploads) {
    expect([up.method, up.clinic, up.headers["content-type"]]).toEqual(["POST", C.id, "image/jpeg"]);
    expect(up.headers.authorization).toMatch(/^Bearer ey/);
    expect(up.bytes.subarray(0, 2).toString("hex") + up.bytes.subarray(-2).toString("hex")).toBe("ffd8ffd9");
  }
  expect(state.sends).toEqual([{ p_clinic: C.id, p_audience: "everyone", p_body: "Look at these", p_photo_paths: state.uploads.map((u) => u.path) }]);
  // Opened again: none.
  await messageDialog(page);
  await expect(d).toBeVisible();
  await expect(thumbs(d)).toHaveCount(0);
});

test("with no photo the call is exactly today's, and one photo is one photo", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Hello");
  await send(d).click();
  await expect(recap(d)).toHaveText("Send this message?\nTo Everyone (2 players):\n\nHello");
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.sends).toEqual([{ p_clinic: C.id, p_audience: "everyone", p_body: "Hello" }]);
  expect(state.uploads).toHaveLength(0);
  await messageDialog(page);
  await d.locator("#m-body").fill("Hello");
  await pick(d, [await jpeg(page, "a.jpg")]);
  await send(d).click();
  await expect(recap(d)).toContainText("With 1 photo.");
});

test("a large sideways photo arrives upright, 1600 on its long side and under 1 MB", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Big ones");
  await pick(d, [sideways(await jpeg(page, "phone.jpg", 3200, 2400)), await jpeg(page, "noise.jpg", 2400, 2400, true)]);
  await expect(thumbs(d)).toHaveCount(2, { timeout: 20_000 });
  await send(d).click();
  await expect(recap(d)).toContainText("With 2 photos.");
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  for (const up of state.uploads) expect(up.bytes.length).toBeLessThan(1_000_000);
  // A quarter turn clockwise puts the left half (red) on top.
  expect(await look(page, state.uploads[0].bytes)).toEqual({ w: 1200, h: 1600, top: "red", bottom: "blue" });
  expect(await look(page, state.uploads[1].bytes)).toMatchObject({ w: 1600, h: 1600 });
});

test("one that no quality brings under 1 MB is made smaller until it fits", async ({ page }) => {
  // No picture drawn here is that stubborn, so the encoder is: a byte a pixel
  // at any quality. 1600 is 2.56 MB, 1200 is 1.44 MB, 900 is 0.81 MB.
  await page.addInitScript(() => {
    const real = HTMLCanvasElement.prototype.toBlob;
    HTMLCanvasElement.prototype.toBlob = function (done, ...how) {
      real.call(this, (b) => done(new Blob([b, new Uint8Array(Math.max(0, this.width * this.height - b.size))], { type: b.type })), ...how);
    };
  });
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Stubborn");
  await pick(d, [await jpeg(page, "a.jpg", 1600, 1600)]);
  await send(d).click();
  await expect(recap(d)).toContainText("With 1 photo.", { timeout: 20_000 });
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.uploads[0].bytes.length).toBe(810_000);
  expect(await look(page, state.uploads[0].bytes)).toMatchObject({ w: 900, h: 900 });
});

test("an iPhone photo this browser cannot open says so, and the rest still go", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Two of three");
  await pick(d, [await jpeg(page, "a.jpg"), HEIC, await jpeg(page, "b.jpg")]);
  await expect(d.locator("#message-msg")).toHaveText("This browser can't open iPhone photos. Use Safari.");
  await expect(thumbs(d)).toHaveCount(2);
  await send(d).click();
  await expect(recap(d)).toContainText("With 2 photos.");
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.sends[0].p_photo_paths).toHaveLength(2);
});

test("a send that fails is tried again without uploading a photo twice", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Three");
  await pick(d, [await jpeg(page, "a.jpg"), await jpeg(page, "b.jpg"), await jpeg(page, "c.jpg")]);
  await send(d).click();
  await expect(recap(d)).toContainText("With 3 photos.");
  // One of the three is refused: nothing is sent without it, and she is told
  // only once the others are up, or the next try would send the slow one again.
  state.upload = async (n) => {
    if (n === 3) await new Promise((r) => setTimeout(r, 1500));
    return n === 2 ? { status: 500, body: { error: "upload_failed" } } : null;
  };
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("Couldn't add that photo.");
  expect([state.uploads.length, state.sends.length]).toEqual([3, 0]);
  // Then no signal on the one left.
  state.upload = () => "lost";
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("Couldn't reach the server. Check your connection.");
  expect([state.uploads.length, state.sends.length]).toEqual([4, 0]);
  // Then it goes up, and the message itself is refused.
  state.upload = () => null;
  state.send = () => ({ status: 400, body: { code: "22001", message: "message_too_long", details: null, hint: null } });
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("That is too long. Shorten it.");
  expect(state.uploads).toHaveLength(5);
  // Shorter words: read back again, and the photos already up are used.
  state.send = () => null;
  await d.locator("#m-body").fill("3");
  await send(d).click();
  await expect(recap(d)).toContainText("With 3 photos.");
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.uploads).toHaveLength(5);
  expect(state.sends).toHaveLength(1);
  expect(new Set(state.sends[0].p_photo_paths).size).toBe(3);
});

test("a photo the server no longer has is uploaded again on the next try", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Words");
  await pick(d, [await jpeg(page, "a.jpg")]);
  await send(d).click();
  state.send = () => ({ status: 400, body: { code: "P0002", message: "photo_not_found", details: null, hint: null } });
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("Couldn't add that photo.");
  state.send = () => null;
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.uploads).toHaveLength(2);
  expect(state.sends.map((x) => x.p_photo_paths)).toEqual([[state.uploads[1].path]]);
});

test("a send whose answer was lost goes once, and other words after it take fresh copies", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("First words");
  await pick(d, [await jpeg(page, "a.jpg")]);
  await send(d).click();
  state.send = () => "lost";
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("Couldn't reach the server. Check your connection.");
  state.send = () => null;
  await confirmClick(send(d));   // the same again: it had gone
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.sends).toHaveLength(1);
  expect(state.uploads).toHaveLength(1);

  await messageDialog(page);
  await d.locator("#m-body").fill("Second words");
  await pick(d, [await jpeg(page, "b.jpg")]);
  await send(d).click();
  state.send = () => "lost";
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("Couldn't reach the server. Check your connection.");
  state.send = () => null;
  await d.locator("#m-body").fill("Third words");
  await send(d).click();
  await expect(recap(d)).toContainText("Third words");
  await confirmClick(send(d));
  await expect(d).toBeHidden();
  expect(state.sends.map((s) => s.p_body)).toEqual(["First words", "Second words", "Third words"]);
  expect(state.sends[2].p_photo_paths).not.toEqual(state.sends[1].p_photo_paths);

  // The same words with one more photo is another message too.
  await messageDialog(page);
  await d.locator("#m-body").fill("Fourth words");
  await pick(d, [await jpeg(page, "c.jpg")]);
  await send(d).click();
  state.send = () => "lost";
  await confirmClick(send(d));
  await expect(d.locator("#message-msg")).toHaveText("Couldn't reach the server. Check your connection.");
  state.send = () => null;
  await pick(d, [await jpeg(page, "d.jpg")]);
  await expect(thumbs(d)).toHaveCount(2);
  await send(d).click();
  await expect(recap(d)).toContainText("With 2 photos.");
  await confirmClick(send(d));
  await expect(d).toBeHidden();
  expect(state.sends.slice(3).map((s) => s.p_photo_paths.length)).toEqual([1, 2]);
});

test("a photo added or taken off after the recap is read back before it goes", async ({ page }) => {
  const { state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Words");
  await pick(d, [await jpeg(page, "a.jpg"), await jpeg(page, "b.jpg")]);
  await send(d).click();
  await expect(recap(d)).toContainText("With 2 photos.");
  await d.locator("#m-photo-list").getByRole("button", { name: "Remove" }).first().click();
  await expect(recap(d)).toBeHidden();
  await expect(send(d)).toHaveText("Send");
  await confirmClick(send(d));
  await expect(recap(d)).toContainText("With 1 photo.");
  // Picked and Send at once: the recap waits for a photo still being made ready.
  const slow = await jpeg(page, "slow.jpg", 2400, 2400, true);
  await pick(d, [slow]);
  await confirmClick(send(d));
  await expect(recap(d)).toContainText("With 2 photos.", { timeout: 20_000 });
  expect(state.sends).toHaveLength(0);
});

test("one player gets no photos, the dialog says so, and they are kept for when she switches back", async ({ page }) => {
  const { server, state } = await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Just you");
  await pick(d, [await jpeg(page, "a.jpg")]);
  await expect(thumbs(d)).toHaveCount(1);
  await d.locator("#m-audience").selectOption("player");
  await expect(d.getByRole("button", { name: "Add photos" })).toBeHidden();
  await expect(thumbs(d)).toBeHidden();
  const cannot = d.getByText("Photos can't go to one player.");
  await expect(cannot).toBeVisible();
  await d.locator("#m-player").selectOption(ANN.id);
  await send(d).click();
  await expect(recap(d)).toHaveText("Send this message?\nTo Ann Able:\n\nJust you");
  await d.locator("#m-audience").selectOption("in");
  await expect(d.getByRole("button", { name: "Add photos" })).toBeVisible();
  await expect(thumbs(d)).toBeVisible();
  await expect(cannot).toBeHidden();
  await confirmClick(send(d));
  await expect(recap(d)).toContainText("With 1 photo.");
  await d.locator("#m-audience").selectOption("player");
  await confirmClick(send(d));
  await expect(recap(d)).toHaveText("Send this message?\nTo Ann Able:\n\nJust you");
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(server.last("admin_message_player")).toEqual({ p_player: ANN.id, p_body: "Just you", p_clinic: C.id });
  expect([state.uploads.length, state.sends.length]).toEqual([0, 0]);
  // From a roster name the dialog starts on one player: no button there either.
  await page.locator(`#clinic-${C.id}`).getByRole("button", { name: "Bea Baker" }).click();
  await expect(d.locator("#m-player")).toHaveValue(BEA.id);
  await expect(cannot).toBeHidden();
  await expect(d.getByRole("button", { name: "Add photos" })).toBeHidden();
});

test("a photo still being made ready when she closes the dialog never lands in the next one", async ({ page }) => {
  await photoServer(page);
  const d = await messageDialog(page);
  await pick(d, [await jpeg(page, "slow.jpg", 2400, 2400, true)]);
  await d.getByRole("button", { name: "Cancel" }).click();
  await messageDialog(page);
  await page.waitForTimeout(3000);
  await expect(thumbs(d)).toHaveCount(0);
});

test("a broken file says so, and the iPhone sentence wins when both are picked", async ({ page }) => {
  await photoServer(page);
  const d = await messageDialog(page), broken = { name: "a.jpg", mimeType: "image/jpeg", buffer: Buffer.from("no") };
  await pick(d, [broken]);
  await expect(d.locator("#message-msg")).toHaveText("Couldn't add that photo.");
  await pick(d, [HEIC, broken]);
  await expect(d.locator("#message-msg")).toHaveText("This browser can't open iPhone photos. Use Safari.");
});

test("on a short laptop screen, the photo error and then Yes, send are in sight", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 680 });
  await photoServer(page);
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Words");
  await pick(d, [await jpeg(page, "a.jpg"), HEIC]);
  await expect(d.getByText("Use Safari.")).toBeInViewport({ ratio: 1 });
  await expect(thumbs(d)).toHaveCount(1);
  await send(d).click();
  await expect(recap(d)).toContainText("With 1 photo.");
  await expect(send(d)).toBeInViewport({ ratio: 1 });
});

// The review of 2026-12-31: "Yes, send", then a change of mind while the photos
// were still going up, and the old message went out all the same.
for (const [name, act, left] of [
  ["Cancel", (d) => d.getByRole("button", { name: "Cancel" }).click(), null],
  ["Escape", (d) => d.press("Escape"), null],
  ["a photo taken off", (d) => d.locator("#m-photo-list").getByRole("button", { name: "Remove" }).first().click(), { body: "Words", photos: 1 }],
  ["a corrected word", (d) => d.locator("#m-body").fill("Corrected"), { body: "Corrected", photos: 2 }],
]) test(`${name} while the photos go up stops the message`, async ({ page }) => {
  const { state } = await photoServer(page);
  let up; const held = new Promise((r) => { up = r; });
  state.upload = () => held;
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Words");
  await pick(d, [await jpeg(page, "wrong.jpg"), await jpeg(page, "ok.jpg")]);
  await send(d).click();
  await expect(recap(d)).toContainText("With 2 photos.");
  await confirmClick(send(d));
  await expect.poll(() => state.uploads.length).toBe(2);
  await act(d);
  up(null);
  if (left) await expect(send(d)).toBeEnabled();
  await page.waitForTimeout(500);
  expect(state.sends).toEqual([]);
  await expect(page.locator("#msg")).not.toHaveText("Sent.");
  if (!left) { await expect(d).toBeHidden(); return; }
  await expect(send(d)).toHaveText("Send");
  await send(d).click();
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.sends.map((x) => [x.p_body, x.p_photo_paths.length])).toEqual([[left.body, left.photos]]);
  expect(state.uploads).toHaveLength(2);   // what was up already is not sent up again
});

test("a message canceled while its photos go up does not hold the next one", async ({ page }) => {
  const { state } = await photoServer(page);
  let up; const held = new Promise((r) => { up = r; });
  state.upload = (n) => n === 1 ? held : null;
  const d = await messageDialog(page);
  await d.locator("#m-body").fill("Old");
  await pick(d, [await jpeg(page, "a.jpg")]);
  await send(d).click();
  await confirmClick(send(d));
  await expect.poll(() => state.uploads.length).toBe(1);
  await d.getByRole("button", { name: "Cancel" }).click();
  await messageDialog(page);
  await d.locator("#m-body").fill("New");
  await pick(d, [await jpeg(page, "b.jpg")]);
  await send(d).click();
  await expect(recap(d)).toContainText("With 1 photo.");
  up(null);   // the old one lands between her two taps
  await confirmClick(send(d));
  await expect(page.locator("#msg")).toHaveText("Sent.");
  expect(state.sends.map((x) => [x.p_body, x.p_photo_paths])).toEqual([["New", [`${C.id}/2.jpg`]]]);
});

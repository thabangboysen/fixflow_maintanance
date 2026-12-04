import sharp from "sharp";
import { describe, expect, it } from "vitest";
import { validateReportPhoto } from "./report-photo.server";

const basePath = "user-id/report-id";

async function createJpeg() {
  return sharp({
    create: {
      width: 2,
      height: 2,
      channels: 3,
      background: { r: 10, g: 20, b: 30 },
    },
  })
    .jpeg()
    .toBuffer();
}

async function createAnimatedWebp() {
  const frames = await Promise.all(
    [255, 0].map((red) =>
      sharp({
        create: {
          width: 2,
          height: 2,
          channels: 4,
          background: { r: red, g: 0, b: 0, alpha: 1 },
        },
      })
        .png()
        .toBuffer(),
    ),
  );

  return sharp(frames, { join: { animated: true } })
    .webp({ loop: 0, delay: [100, 100] })
    .toBuffer();
}

async function createOversizedPng() {
  return sharp({
    create: {
      width: 6400,
      height: 6400,
      channels: 3,
      background: { r: 0, g: 0, b: 0 },
    },
  })
    .png()
    .toBuffer();
}

describe("report photo validation", () => {
  it("decodes and re-encodes a JPEG whose bytes and extension agree", async () => {
    const image = await createJpeg();

    const result = await validateReportPhoto(image, `${basePath}.jpg`);
    const metadata = await sharp(result.bytes).metadata();

    expect(result.contentType).toBe("image/jpeg");
    expect(metadata.format).toBe("jpeg");
  });

  it("rejects a file extension that does not match the decoded image", async () => {
    const image = await createJpeg();

    await expect(validateReportPhoto(image, `${basePath}.png`)).rejects.toThrow(
      "matching file extension",
    );
  });

  it("rejects malformed image content", async () => {
    await expect(
      validateReportPhoto(new Uint8Array([0x89, 0x50, 0x4e, 0x47]), `${basePath}.png`),
    ).rejects.toThrow("valid supported image");
  });

  it("rejects files exceeding the storage size limit", async () => {
    await expect(
      validateReportPhoto(new Uint8Array(8 * 1024 * 1024 + 1), `${basePath}.jpg`),
    ).rejects.toThrow("under 8 MB");
  });

  it("rejects animated images", async () => {
    const image = await createAnimatedWebp();

    expect((await sharp(image).metadata()).pages).toBe(2);
    await expect(validateReportPhoto(image, `${basePath}.webp`)).rejects.toThrow("single-frame");
  });

  it("rejects images exceeding 40 megapixels", async () => {
    const image = await createOversizedPng();
    const metadata = await sharp(image).metadata();

    expect(metadata.width).toBe(6400);
    expect(metadata.height).toBe(6400);
    await expect(validateReportPhoto(image, `${basePath}.png`)).rejects.toThrow(
      "valid supported image",
    );
  });
});

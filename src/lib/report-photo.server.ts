import sharp from "sharp";

const MAX_UPLOAD_BYTES = 8 * 1024 * 1024;
const MAX_INPUT_PIXELS = 40_000_000;

type SupportedFormat = "jpeg" | "png" | "webp";

const CONTENT_TYPES: Record<SupportedFormat, string> = {
  jpeg: "image/jpeg",
  png: "image/png",
  webp: "image/webp",
};

function isSupportedFormat(format: string | undefined): format is SupportedFormat {
  return format === "jpeg" || format === "png" || format === "webp";
}

function extensionMatchesFormat(path: string, format: SupportedFormat) {
  const extension = path.split(".").at(-1)?.toLowerCase();
  return format === "jpeg" ? extension === "jpg" || extension === "jpeg" : extension === format;
}

export async function validateReportPhoto(bytes: Uint8Array, path: string) {
  if (bytes.byteLength === 0 || bytes.byteLength > MAX_UPLOAD_BYTES) {
    throw new Error("Choose a non-empty image under 8 MB.");
  }

  type ImageMetadata = Awaited<ReturnType<ReturnType<typeof sharp>["metadata"]>>;
  let metadata: ImageMetadata;
  try {
    metadata = await sharp(bytes, {
      failOn: "error",
      limitInputPixels: MAX_INPUT_PIXELS,
    }).metadata();
  } catch (error) {
    console.error("[Report photo] Image metadata could not be read.", error);
    throw new Error("The uploaded file is not a valid supported image.");
  }

  const format = metadata.format;
  if (
    !isSupportedFormat(format) ||
    !extensionMatchesFormat(path, format) ||
    !metadata.width ||
    !metadata.height ||
    (metadata.pages ?? 1) !== 1
  ) {
    throw new Error(
      "Upload a single-frame JPEG, PNG or WebP image with a matching file extension.",
    );
  }

  let output: Buffer;
  try {
    const image = sharp(bytes, {
      failOn: "error",
      limitInputPixels: MAX_INPUT_PIXELS,
    }).rotate();
    if (format === "jpeg") {
      output = await image.jpeg({ quality: 85, mozjpeg: true }).toBuffer();
    } else if (format === "png") {
      output = await image.png({ compressionLevel: 8 }).toBuffer();
    } else {
      output = await image.webp({ quality: 85 }).toBuffer();
    }
  } catch (error) {
    console.error("[Report photo] Image decoding or re-encoding failed.", error);
    throw new Error("The uploaded file could not be decoded as a valid image.");
  }

  if (output.byteLength > MAX_UPLOAD_BYTES) {
    throw new Error("The validated image exceeds the 8 MB storage limit.");
  }

  return {
    bytes: output,
    contentType: CONTENT_TYPES[format],
  };
}

async function rejectAndRemoveUpload(
  storage: ReturnType<
    Awaited<
      typeof import("@/integrations/supabase/client.server")
    >["supabaseAdmin"]["storage"]["from"]
  >,
  path: string,
  message: string,
): Promise<never> {
  const { error } = await storage.remove([path]);
  if (error) {
    throw new Error(`${message} Storage cleanup failed: ${error.message}`);
  }
  throw new Error(message);
}

export async function sanitizeUploadedReportPhoto(path: string) {
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  const storage = supabaseAdmin.storage.from("report-photos");
  const { data: original, error: downloadError } = await storage.download(path);
  if (downloadError || !original) {
    throw new Error("Could not read the uploaded report photo for validation.");
  }
  if (original.size > MAX_UPLOAD_BYTES) {
    return rejectAndRemoveUpload(
      storage,
      path,
      "The uploaded file exceeds the 8 MB storage limit.",
    );
  }

  let validated: Awaited<ReturnType<typeof validateReportPhoto>>;
  try {
    validated = await validateReportPhoto(new Uint8Array(await original.arrayBuffer()), path);
  } catch (error) {
    const message = error instanceof Error ? error.message : "The uploaded image was rejected.";
    return rejectAndRemoveUpload(storage, path, message);
  }

  const { error: uploadError } = await storage.upload(path, validated.bytes, {
    contentType: validated.contentType,
    upsert: true,
  });
  if (uploadError) {
    const { error: cleanupError } = await storage.remove([path]);
    if (cleanupError) {
      throw new Error(
        `Could not replace the uploaded photo with its validated image. Storage cleanup failed: ${cleanupError.message}`,
      );
    }
    throw new Error(`Could not store the validated report photo: ${uploadError.message}`);
  }
}

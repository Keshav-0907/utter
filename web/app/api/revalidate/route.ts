import { revalidatePath, revalidateTag } from "next/cache";

/**
 * Called by the release workflow right after it publishes a build, so the site shows the new
 * version straight away instead of at its next hourly check. Needs SITE_REVALIDATE_SECRET.
 */
export async function POST(request: Request) {
  const secret = process.env.SITE_REVALIDATE_SECRET;
  if (!secret || request.headers.get("authorization") !== `Bearer ${secret}`) {
    return Response.json({ refreshed: false }, { status: 401 });
  }
  revalidateTag("release", { expire: 0 });
  revalidatePath("/", "layout");
  return Response.json({ refreshed: true });
}

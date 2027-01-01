import { NextRequest, NextResponse } from "next/server";
import {
  buildAlerts,
  buildBriefs,
  buildFeedback,
  buildFeed,
  buildMap,
  buildOverview,
  buildReports,
  buildTopics,
  buildTrends,
} from "@/lib/aggregate";

// Always fetch fresh data - this is a live intelligence dashboard.
export const dynamic = "force-dynamic";
export const revalidate = 0;

export async function GET(request: NextRequest) {
  const view = request.nextUrl.searchParams.get("view") || "overview";
  const limitRaw = Number(request.nextUrl.searchParams.get("limit") || 30);
  const limit = Number.isFinite(limitRaw) ? Math.min(100, Math.max(5, limitRaw)) : 30;
  try {
    switch (view) {
      case "map":
        return NextResponse.json(await buildMap());
      case "trends":
        return NextResponse.json(await buildTrends());
      case "topics":
        return NextResponse.json(await buildTopics());
      case "feed":
        return NextResponse.json(await buildFeed(limit));
      case "alerts":
        return NextResponse.json(await buildAlerts());
      case "briefs":
        return NextResponse.json(await buildBriefs());
      case "reports":
        return NextResponse.json(await buildReports());
      case "feedback":
        return NextResponse.json(await buildFeedback());
      case "overview":
      default:
        return NextResponse.json(await buildOverview());
    }
  } catch (err) {
    // PostgrestError is not always an Error instance, so fall back to its
    // .message property before String() (which yields "[object Object]").
    const message =
      err instanceof Error
        ? err.message
        : typeof err === "object" && err !== null && "message" in err
          ? String((err as { message: unknown }).message)
          : String(err);
    return NextResponse.json(
      { error: describeDbError(message) },
      { status: 500, headers: { "Cache-Control": "no-store" } }
    );
  }
}

// Turn network-level Supabase failures into an actionable message. A free
// Supabase project that is paused or deleted makes every query fail with
// "TypeError: fetch failed" (the host no longer resolves), which hides the
// real cause from whoever opens the dashboard.
function describeDbError(message: string): string {
  if (!/fetch failed|ENOTFOUND|EAI_AGAIN|getaddrinfo|ECONNREFUSED/i.test(message)) {
    return message;
  }
  let host = "";
  try {
    host = new URL(process.env.SUPABASE_URL || "").host;
  } catch {
    // Ignore a malformed or missing URL; the generic message still applies.
  }
  const target = host ? ` (${host})` : "";
  return (
    `Database unreachable${target}. The Supabase project is paused, deleted, ` +
    `or SUPABASE_URL is wrong. Restore the project or create a new one, then ` +
    `update SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (${message}).`
  );
}

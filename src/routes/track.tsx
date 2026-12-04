import { useEffect, useState, type FormEvent } from "react";
import { createFileRoute, Link } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import {
  Activity,
  ArrowLeft,
  CheckCircle2,
  ChevronRight,
  CircleHelp,
  ClipboardList,
  Droplets,
  Hammer,
  Home,
  Loader2,
  MapPin,
  Phone,
  Plus,
  ShieldCheck,
  Sparkles,
  User,
  Zap,
} from "lucide-react";
import { Wordmark } from "@/components/Wordmark";
import { PriorityBadge, StatusBadge } from "@/components/StatusBadge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { trackStudentReports } from "@/lib/student.functions";
import { getSupabaseClient } from "@/integrations/supabase/client";
import { NotificationCenter } from "@/components/notifications/NotificationCenter";
import residencePhoto from "@/assets/residence-court-enhanced.jpg";

const hasBrowserSupabaseConfig = Boolean(
  import.meta.env["VITE_SUPABASE_URL"] && import.meta.env["VITE_SUPABASE_PUBLISHABLE_KEY"],
);

export const Route = createFileRoute("/track")({
  validateSearch: (search: Record<string, unknown>): { reportId?: string | undefined } => ({
    reportId:
      typeof search["reportId"] === "string" &&
      /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
        search["reportId"],
      )
        ? search["reportId"]
        : undefined,
  }),
  head: () => ({
    meta: [
      { title: "My Reports · Corridor Hills Maintenance" },
      {
        name: "description",
        content: "Track the progress of maintenance problems you reported at Corridor Hills.",
      },
      { property: "og:title", content: "My Reports · Corridor Hills Maintenance" },
      {
        property: "og:description",
        content: "See the status and updates for every problem you have reported.",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: TrackPage,
});

type TrackedReport = {
  id: string;
  reference: string;
  category: string;
  description: string;
  status: Parameters<typeof StatusBadge>[0]["status"];
  priority: Parameters<typeof PriorityBadge>[0]["priority"];
  createdAt: string;
  completedAt: string | null;
  verifiedAt: string | null;
  roomLabel: string;
  photoUrl: string | null;
  updates: {
    id: string;
    action: string;
    previousStatus: string | null;
    newStatus: string | null;
    createdAt: string;
  }[];
};

type PublicTrackedReport = {
  reference: string;
  category: string;
  status: Parameters<typeof StatusBadge>[0]["status"];
  createdAt: string;
  updatedAt: string;
};

const CATEGORY_ICONS: Record<string, typeof Zap> = {
  Electrical: Zap,
  Plumbing: Droplets,
  "Broken/Damaged": Hammer,
  Cleaning: Sparkles,
  "Safety/Security": ShieldCheck,
  Other: CircleHelp,
};

const OPEN_STATUSES = ["Submitted", "Acknowledged", "Assigned"] as const;

function firstName(fullName: string) {
  return fullName.trim().split(/\s+/)[0] ?? fullName;
}

function TrackPage() {
  const { reportId } = Route.useSearch();
  const track = useServerFn(trackStudentReports);
  const [studentNumber, setStudentNumber] = useState("");
  const [studentName, setStudentName] = useState<string | null>(null);
  const [reports, setReports] = useState<TrackedReport[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [initializing, setInitializing] = useState(true);
  const [authenticated, setAuthenticated] = useState(false);
  const [panel, setPanel] = useState<"contact" | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);
  const [trackingReference, setTrackingReference] = useState("");
  const [publicTrackedReport, setPublicTrackedReport] = useState<PublicTrackedReport | null>(null);
  const [trackingBusy, setTrackingBusy] = useState(false);
  const [trackingError, setTrackingError] = useState<string | null>(null);

  async function lookupPublicReport(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setTrackingBusy(true);
    setTrackingError(null);
    setPublicTrackedReport(null);
    try {
      const response = await fetch("/api/student/reports", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ intent: "track", reference: trackingReference.trim() }),
      });
      const result: { report?: PublicTrackedReport; error?: string } = await response.json();
      if (!response.ok || !result.report) {
        throw new Error(result.error ?? "Could not find a report with that reference.");
      }
      setPublicTrackedReport(result.report);
    } catch (error) {
      setTrackingError(
        error instanceof Error ? error.message : "Could not find a report with that reference.",
      );
    } finally {
      setTrackingBusy(false);
    }
  }

  useEffect(() => {
    if (!hasBrowserSupabaseConfig) {
      setAuthenticated(false);
      setInitializing(false);
      return;
    }

    let cancelled = false;
    async function loadReports() {
      setBusy(true);
      setLoadError(null);
      try {
        const { data, error } = await getSupabaseClient().auth.getSession();
        if (error) throw error;
        if (!data.session) {
          if (!cancelled) setAuthenticated(false);
          return;
        }
        if (!cancelled) setAuthenticated(true);
        const result = await track();
        if (cancelled) return;
        setStudentName(result.student.fullName);
        setStudentNumber(result.student.studentNumber);
        setReports(result.reports);
      } catch (e) {
        if (!cancelled) {
          const message =
            e instanceof Error ? e.message : "Something went wrong. Please try again.";
          setLoadError(message);
          toast.error(message);
        }
      } finally {
        if (!cancelled) {
          setBusy(false);
          setInitializing(false);
        }
      }
    }
    void loadReports();
    return () => {
      cancelled = true;
    };
  }, [track, retry]);

  useEffect(() => {
    if (!reportId || !reports?.some((report) => report.id === reportId)) return;
    document.getElementById(`report-${reportId}`)?.scrollIntoView({
      behavior: "smooth",
      block: "center",
    });
  }, [reportId, reports]);

  const openCount = (reports ?? []).filter((r) =>
    (OPEN_STATUSES as readonly string[]).includes(r.status),
  ).length;
  const inProgressCount = (reports ?? []).filter((r) => r.status === "In Progress").length;
  const resolvedCount = (reports ?? []).filter((r) => r.status === "Completed").length;
  const closedCount = (reports ?? []).filter((r) => r.status === "Closed").length;
  const statusBreakdown = [
    { label: "Open", count: openCount, dot: "bg-chart-3" },
    { label: "In Progress", count: inProgressCount, dot: "bg-warning" },
    { label: "Resolved", count: resolvedCount, dot: "bg-success" },
    { label: "Closed", count: closedCount, dot: "bg-muted-foreground" },
  ];

  function focusReports() {
    if (reports) {
      document
        .getElementById("reports-list")
        ?.scrollIntoView({ behavior: "smooth", block: "start" });
    }
  }

  return (
    <div className="report-workspace grid lg:grid-cols-[240px_minmax(0,1fr)]">
      <aside className="report-sidebar flex flex-col border-b border-border px-4 py-5 lg:sticky lg:top-0 lg:h-screen lg:border-r lg:border-b-0">
        <div className="px-2 pb-5 lg:pb-8">
          <Wordmark subtitle="Maintenance System" />
        </div>
        <nav aria-label="Student navigation" className="grid grid-cols-2 gap-2 lg:grid-cols-1">
          <Button
            asChild
            variant="ghost"
            className="report-nav report-soft text-left hover:bg-primary/30 hover:text-primary-foreground"
          >
            <Link to="/">
              <Home />
              Home
            </Link>
          </Button>
          <Button
            asChild
            className="report-nav report-active-nav text-left text-primary-foreground"
            aria-current="page"
          >
            <Link to="/track">
              <ClipboardList />
              My Reports
              <ChevronRight className="ml-auto" />
            </Link>
          </Button>
          <Button
            asChild
            variant="ghost"
            className="report-nav report-soft text-left hover:bg-primary/30 hover:text-primary-foreground"
          >
            <Link to="/report">
              <Plus />
              Report a Problem
            </Link>
          </Button>
          <Button
            asChild
            variant="ghost"
            className="report-nav report-soft text-left hover:bg-primary/30 hover:text-primary-foreground"
          >
            <Link to="/report">
              <User />
              Submit a report
            </Link>
          </Button>
          <Button
            variant="ghost"
            className="report-nav report-soft text-left hover:bg-primary/30 hover:text-primary-foreground"
            onClick={() => setPanel("contact")}
          >
            <Phone />
            Contact Management
          </Button>
        </nav>
        <div className="mt-auto hidden border-t border-border px-2 pt-5 pb-8 lg:block">
          <p className="report-eyebrow text-[10px] font-semibold uppercase tracking-[0.15em]">
            TUT Corridor Hills Residence
          </p>
          <p className="report-soft mt-3 text-xs italic">Safe · Connected · Supported</p>
        </div>
      </aside>

      <div className="flex min-w-0 flex-col">
        <header className="flex h-14 items-center justify-between gap-3 border-b border-border px-5 sm:px-8 lg:px-9">
          <span className="flex items-center gap-2 text-xs sm:text-sm">
            <MapPin className="h-4 w-4 text-accent-foreground" />
            Corridor Hills Residence · TUT eMalahleni Campus
          </span>
          {authenticated && <NotificationCenter role="student" />}
          {studentName && (
            <span className="flex items-center gap-2 rounded-full bg-secondary px-3 py-1 text-xs">
              <span className="flex h-6 w-6 items-center justify-center rounded-full bg-accent text-accent-foreground">
                <User className="h-3.5 w-3.5" />
              </span>
              <span className="hidden sm:inline text-muted-foreground">Student</span>
              <span className="font-semibold">{studentNumber}</span>
            </span>
          )}
        </header>

        <section className="relative isolate overflow-hidden border-b border-border">
          <img
            src={residencePhoto}
            alt="Corridor Hills residence buildings"
            className="absolute inset-0 -z-20 h-full w-full object-cover object-[60%_center]"
          />
          <div className="report-photo-shade absolute inset-0 -z-10" />
          <div className="px-5 py-8 sm:px-8 lg:px-9 lg:py-10">
            <h1 className="font-display text-2xl leading-tight font-bold text-primary-foreground sm:text-3xl report-photo-copy">
              Welcome back{studentName ? `, ${firstName(studentName)}` : ""}
            </h1>
            <p className="report-photo-copy mt-2 max-w-md text-sm leading-6 text-primary-foreground/90">
              Keep your space safe, comfortable and well maintained. Track your reports and stay
              updated in real time.
            </p>
          </div>
        </section>

        <main className="mx-auto grid w-full max-w-[1440px] flex-1 items-start gap-6 px-5 py-8 sm:px-8 lg:grid-cols-[minmax(0,1fr)_300px] lg:gap-7 lg:px-9 lg:py-10">
          <Card className="report-form min-w-0">
            <CardHeader>
              <div className="flex items-start gap-4">
                <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-lg bg-secondary">
                  <ClipboardList className="h-5 w-5" />
                </span>
                <div className="min-w-0">
                  <CardTitle className="font-display text-xl">Track your reports</CardTitle>
                  <CardDescription>
                    Track a public report by its reference, or view private history from your
                    verified student account.
                  </CardDescription>
                </div>
              </div>
            </CardHeader>
            <CardContent className="space-y-4">
              <form
                onSubmit={(event) => void lookupPublicReport(event)}
                className="space-y-3 rounded-md border border-border p-4"
              >
                <div className="space-y-2">
                  <Label htmlFor="publicReportReference">Public report reference</Label>
                  <Input
                    id="publicReportReference"
                    autoComplete="off"
                    maxLength={72}
                    required
                    placeholder="CH-2026-…"
                    value={trackingReference}
                    onChange={(event) => setTrackingReference(event.target.value)}
                  />
                </div>
                <Button type="submit" disabled={trackingBusy} className="w-full sm:w-auto">
                  {trackingBusy ? <Loader2 className="animate-spin" /> : null}
                  Check status
                </Button>
                {trackingError && (
                  <p role="alert" className="text-sm text-destructive">
                    {trackingError}
                  </p>
                )}
                {publicTrackedReport && (
                  <div role="status" className="space-y-2 rounded-md bg-secondary p-3 text-sm">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="font-mono text-xs">{publicTrackedReport.reference}</span>
                      <StatusBadge status={publicTrackedReport.status} />
                    </div>
                    <p>{publicTrackedReport.category}</p>
                    <p className="text-xs text-muted-foreground">
                      Submitted {new Date(publicTrackedReport.createdAt).toLocaleString()} · Updated{" "}
                      {new Date(publicTrackedReport.updatedAt).toLocaleString()}
                    </p>
                    <p className="text-xs text-muted-foreground">
                      Public tracking does not show names, room details, photos or private history.
                    </p>
                  </div>
                )}
              </form>

              {initializing ? (
                <p
                  role="status"
                  className="flex items-center gap-2 py-5 text-sm text-muted-foreground"
                >
                  <Loader2 className="h-4 w-4 animate-spin" />
                  Loading your reports…
                </p>
              ) : !authenticated ? (
                <div className="space-y-3 rounded-md bg-secondary p-4 text-sm">
                  <p>
                    Private report history requires a previously verified student account. A student
                    number alone cannot grant access to reports.
                  </p>
                  <Button asChild>
                    <Link to="/report">Report a problem</Link>
                  </Button>
                </div>
              ) : busy ? (
                <p
                  role="status"
                  className="flex items-center gap-2 py-5 text-sm text-muted-foreground"
                >
                  <Loader2 className="h-4 w-4 animate-spin" />
                  Loading your reports…
                </p>
              ) : reports === null ? (
                <div
                  role="alert"
                  className="space-y-3 rounded-md border border-destructive/20 bg-destructive/5 p-4 text-sm"
                >
                  <p>
                    {loadError ??
                      "Your account could not access student reports. Sign in with the student account linked to your student record."}
                  </p>
                  {authenticated && (
                    <Button
                      type="button"
                      variant="outline"
                      size="sm"
                      onClick={() => setRetry((value) => value + 1)}
                    >
                      Try again
                    </Button>
                  )}
                </div>
              ) : null}

              {reports && (
                <div id="reports-list" className="space-y-3 pt-2">
                  <p className="flex items-center gap-1.5 text-sm text-muted-foreground">
                    <User className="h-3.5 w-3.5" /> Student {studentNumber} · {reports.length}{" "}
                    report{reports.length === 1 ? "" : "s"}
                  </p>
                  {reports.length === 0 && (
                    <p className="text-sm text-muted-foreground">No reports yet.</p>
                  )}
                  {reports.map((r) => {
                    const CategoryIcon = CATEGORY_ICONS[r.category] ?? CircleHelp;
                    return (
                      <div
                        id={`report-${r.id}`}
                        key={r.reference}
                        className="flex items-start gap-4 rounded-lg border border-border p-4 transition-colors hover:bg-secondary/40"
                      >
                        {r.photoUrl ? (
                          <a
                            href={r.photoUrl}
                            target="_blank"
                            rel="noreferrer"
                            className="shrink-0"
                          >
                            <img
                              src={r.photoUrl}
                              alt={`Photo for report ${r.reference}`}
                              className="h-16 w-16 rounded-md object-cover"
                            />
                          </a>
                        ) : (
                          <span className="flex h-12 w-12 shrink-0 items-center justify-center rounded-md bg-secondary">
                            <CategoryIcon className="h-6 w-6" />
                          </span>
                        )}
                        <div className="min-w-0 flex-1">
                          <div className="flex flex-wrap items-center gap-2">
                            <span className="font-mono text-xs text-muted-foreground">
                              {r.reference}
                            </span>
                            <StatusBadge status={r.status} />
                            <PriorityBadge priority={r.priority} />
                            <span className="ml-auto text-xs text-muted-foreground">
                              {new Date(r.createdAt).toLocaleDateString()}
                            </span>
                          </div>
                          <p className="mt-2 font-display text-base font-semibold">{r.category}</p>
                          <p className="text-sm text-muted-foreground">{r.description}</p>
                          <p className="mt-2 text-xs text-muted-foreground">Room {r.roomLabel}</p>
                          {r.completedAt && (
                            <p className="mt-2 text-xs text-muted-foreground">
                              Completion submitted {new Date(r.completedAt).toLocaleString()}
                            </p>
                          )}
                          {r.verifiedAt && (
                            <p className="mt-1 text-xs font-medium text-success-foreground">
                              Last verified and closed {new Date(r.verifiedAt).toLocaleString()}
                            </p>
                          )}
                          {r.updates.length > 0 && (
                            <div className="mt-3 border-t border-border pt-3">
                              <p className="mb-2 text-xs font-semibold">Report updates</p>
                              <ul className="space-y-2">
                                {r.updates.map((update) => (
                                  <li
                                    key={update.id}
                                    className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 text-xs"
                                  >
                                    <span>
                                      {update.action}
                                      {update.previousStatus && update.newStatus
                                        ? ` · ${update.previousStatus} → ${update.newStatus}`
                                        : update.newStatus
                                          ? ` · ${update.newStatus}`
                                          : ""}
                                    </span>
                                    <time
                                      dateTime={update.createdAt}
                                      className="text-muted-foreground"
                                    >
                                      {new Date(update.createdAt).toLocaleString()}
                                    </time>
                                  </li>
                                ))}
                              </ul>
                            </div>
                          )}
                        </div>
                        <ChevronRight className="mt-6 hidden shrink-0 text-muted-foreground sm:block" />
                      </div>
                    );
                  })}
                </div>
              )}

              <Button asChild variant="ghost" className="w-full">
                <Link to="/">
                  <ArrowLeft className="mr-1.5 h-4 w-4" /> Back to home
                </Link>
              </Button>
            </CardContent>
          </Card>

          <aside className="grid gap-4 sm:grid-cols-2 lg:grid-cols-1">
            <div className="rounded-lg border border-border bg-card p-4 text-card-foreground">
              <div className="flex items-center gap-3">
                <span className="flex h-10 w-10 items-center justify-center rounded-full bg-success/20">
                  <CheckCircle2 className="h-5 w-5 text-success-foreground" />
                </span>
                <div className="min-w-0 flex-1">
                  <p className="font-display text-sm font-semibold">Your reports</p>
                  <p className="text-xs text-muted-foreground">
                    {reports
                      ? `${openCount} active report${openCount === 1 ? "" : "s"}`
                      : "Look up to see them"}
                  </p>
                </div>
                <Button
                  variant="ghost"
                  size="icon"
                  className="h-8 w-8"
                  onClick={focusReports}
                  aria-label="View your reports"
                >
                  <ChevronRight className="h-4 w-4" />
                </Button>
              </div>
            </div>

            <div className="rounded-lg border border-border bg-card p-4 text-card-foreground">
              <p className="flex items-center gap-2 font-display text-sm font-semibold">
                <Activity className="h-4 w-4" /> Report status
              </p>
              <ul className="mt-3 space-y-2">
                {statusBreakdown.map((row) => (
                  <li key={row.label} className="flex items-center gap-2 text-xs">
                    <span className={`h-2.5 w-2.5 rounded-full ${row.dot}`} />
                    <span className="text-muted-foreground">{row.label}</span>
                    <span className="ml-auto font-semibold">{reports ? row.count : "–"}</span>
                  </li>
                ))}
              </ul>
            </div>

            <div className="rounded-lg border border-border bg-card p-4 text-card-foreground">
              <p className="flex items-center gap-2 font-display text-sm font-semibold">
                <Zap className="h-4 w-4" /> Quick actions
              </p>
              <div className="mt-3 space-y-2">
                <Button
                  asChild
                  variant="secondary"
                  className="h-10 w-full justify-between rounded-md bg-secondary/60 text-card-foreground hover:bg-secondary"
                >
                  <Link to="/report">
                    <span className="flex items-center gap-2 text-xs font-medium">
                      <Plus className="h-4 w-4 text-accent-foreground" />
                      Report a Problem
                    </span>
                    <ChevronRight className="h-4 w-4 text-muted-foreground" />
                  </Link>
                </Button>
                <Button
                  variant="secondary"
                  className="h-10 w-full justify-between rounded-md bg-secondary/60 text-card-foreground hover:bg-secondary"
                  onClick={focusReports}
                >
                  <span className="flex items-center gap-2 text-xs font-medium">
                    <ClipboardList className="h-4 w-4 text-primary" />
                    View All Reports
                  </span>
                  <ChevronRight className="h-4 w-4 text-muted-foreground" />
                </Button>
                <Button
                  variant="secondary"
                  className="h-10 w-full justify-between rounded-md bg-secondary/60 text-card-foreground hover:bg-secondary"
                  onClick={() => setPanel("contact")}
                >
                  <span className="flex items-center gap-2 text-xs font-medium">
                    <Phone className="h-4 w-4 text-primary" />
                    Contact Management
                  </span>
                  <ChevronRight className="h-4 w-4 text-muted-foreground" />
                </Button>
                <Button
                  asChild
                  variant="secondary"
                  className="h-10 w-full justify-between rounded-md bg-secondary/60 text-card-foreground hover:bg-secondary"
                >
                  <Link to="/report">
                    <span className="flex items-center gap-2 text-xs font-medium">
                      <User className="h-4 w-4 text-primary" />
                      Submit a report
                    </span>
                    <ChevronRight className="h-4 w-4 text-muted-foreground" />
                  </Link>
                </Button>
              </div>
            </div>

            <div className="rounded-lg border border-border bg-gradient-to-br from-secondary to-accent/15 p-4 text-card-foreground">
              <div className="flex items-center gap-3">
                <span className="flex h-10 w-10 items-center justify-center rounded-full bg-accent">
                  <ShieldCheck className="h-5 w-5 text-accent-foreground" />
                </span>
                <div>
                  <p className="font-display text-sm font-semibold">Need help?</p>
                  <p className="text-xs text-muted-foreground">Our team is here to assist you.</p>
                </div>
              </div>
              <Button className="mt-3 w-full" onClick={() => setPanel("contact")}>
                Contact us
              </Button>
            </div>
          </aside>
        </main>

        <footer className="mt-auto flex flex-wrap items-center justify-between gap-2 border-t border-border px-5 py-4 text-xs report-soft sm:px-8 lg:px-9">
          <p>
            Corridor Hills Maintenance System <span className="mx-1">·</span> TUT eMalahleni Campus
          </p>
          <p>
            Report <span className="mx-1">·</span> Track <span className="mx-1">·</span> Done
          </p>
        </footer>
      </div>

      <Dialog
        open={panel !== null}
        onOpenChange={(open) => {
          if (!open) setPanel(null);
        }}
      >
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Contact Management</DialogTitle>
            <DialogDescription>
              For report updates or residence and room questions, contact the Corridor Hills
              residence office.
            </DialogDescription>
          </DialogHeader>
          <p className="text-sm leading-6 text-muted-foreground">
            For an existing maintenance request, use My Reports to check updates from the
            maintenance team.
          </p>
          <Button asChild>
            <Link to="/track">
              My Reports
              <ArrowLeft className="ml-2" />
            </Link>
          </Button>
        </DialogContent>
      </Dialog>
    </div>
  );
}

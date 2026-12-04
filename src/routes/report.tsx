import { useState } from "react";
import { createFileRoute, Link } from "@tanstack/react-router";
import { toast } from "sonner";
import {
  ArrowLeft,
  ArrowRight,
  CheckCircle2,
  ChevronRight,
  CircleHelp,
  ClipboardList,
  Eye,
  Home,
  Info,
  Loader2,
  MapPin,
  Phone,
  Send,
  UserRound,
  Wrench,
  Zap,
} from "lucide-react";
import { Wordmark } from "@/components/Wordmark";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import residencePhoto from "@/assets/residence-court-enhanced.jpg";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Textarea } from "@/components/ui/textarea";
import { PROBLEM_CATEGORIES, type ProblemCategory } from "@/lib/categories";
import {
  publicStudentReportClaimSchema,
  type PublicStudentReportClaim,
} from "@/lib/public-student-report";

export const Route = createFileRoute("/report")({
  head: () => ({
    meta: [
      { title: "Report a problem · Corridor Hills Maintenance" },
      {
        name: "description",
        content:
          "Submit a public maintenance report at Corridor Hills using your student and room details.",
      },
      { property: "og:title", content: "Report a problem · Corridor Hills Maintenance" },
      {
        property: "og:description",
        content: "Student maintenance reporting with instant reference numbers.",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: ReportPage,
});

function ReportPage() {
  const [photo, setPhoto] = useState<File | null>(null);
  const [details, setDetails] = useState({
    studentNumber: "",
    roomNumber: "",
    firstName: "",
    surname: "",
  });
  const [claim, setClaim] = useState<PublicStudentReportClaim | null>(null);
  const [category, setCategory] = useState<ProblemCategory | "">("");
  const [description, setDescription] = useState("");
  const [reference, setReference] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [panel, setPanel] = useState<"help" | "contact" | null>(null);
  const step = reference ? 3 : claim ? 2 : 1;

  const errorText = (e: unknown) =>
    e instanceof Error ? e.message : "Something went wrong. Please try again.";

  function continueToReport() {
    const parsed = publicStudentReportClaimSchema.safeParse(details);
    if (!parsed.success) {
      toast.error(parsed.error.issues[0]?.message ?? "Complete all student and room details.");
      return;
    }
    setDetails(parsed.data);
    setClaim(parsed.data);
  }

  async function submitReport() {
    if (!claim) return;
    if (!category) {
      toast.error("Choose what kind of problem it is.");
      return;
    }
    setBusy(true);
    try {
      const form = new FormData();
      form.set("intent", "submit");
      form.set("studentNumber", claim.studentNumber);
      form.set("roomNumber", claim.roomNumber);
      form.set("firstName", claim.firstName);
      form.set("surname", claim.surname);
      form.set("category", category);
      form.set("description", description.trim());
      if (photo) form.set("photo", photo);
      const response = await fetch("/api/student/reports", { method: "POST", body: form });
      const result: { reference?: string; error?: string } = await response.json();
      if (!response.ok || !result.reference) {
        throw new Error(result.error ?? "Could not submit the maintenance report.");
      }
      setReference(result.reference);
    } catch (e) {
      toast.error(errorText(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="report-workspace grid lg:grid-cols-[240px_minmax(0,1fr)]">
      <aside className="report-sidebar flex flex-col border-b border-border px-4 py-5 lg:sticky lg:top-0 lg:h-screen lg:border-r lg:border-b-0">
        <div className="px-2 pb-5 lg:pb-8">
          <Wordmark subtitle="Maintenance System" />
        </div>
        <nav aria-label="Student navigation" className="grid grid-cols-2 gap-2 lg:grid-cols-1">
          <Button asChild className="report-nav report-active-nav text-primary-foreground">
            <Link to="/report" aria-current="page">
              <Home />
              Report a Problem
              <ChevronRight className="ml-auto" />
            </Link>
          </Button>
          <Button
            asChild
            variant="ghost"
            className="report-nav report-soft hover:bg-primary/30 hover:text-primary-foreground"
          >
            <Link to="/track">
              <ClipboardList />
              My Requests
            </Link>
          </Button>
          <Button
            variant="ghost"
            className="report-nav report-soft hover:bg-primary/30 hover:text-primary-foreground"
            onClick={() => setPanel("help")}
          >
            <CircleHelp />
            Help
          </Button>
          <Button
            variant="ghost"
            className="report-nav report-soft hover:bg-primary/30 hover:text-primary-foreground"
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

      <div className="min-w-0">
        <header className="flex h-14 items-center justify-between gap-3 border-b border-border px-5 sm:px-8 lg:justify-end">
          <span className="flex items-center gap-2 text-xs sm:text-sm">
            <MapPin className="h-4 w-4 text-accent-foreground" />
            Corridor Hills Residence
          </span>
          <Button
            variant="ghost"
            className="px-2 text-foreground hover:bg-secondary"
            onClick={() => setPanel("help")}
          >
            <CircleHelp />
            Help
          </Button>
        </header>

        <main className="mx-auto grid max-w-[1440px] items-start gap-6 px-5 py-8 sm:px-8 lg:grid-cols-[minmax(0,1.3fr)_minmax(280px,1fr)] lg:gap-7 lg:px-9 lg:py-10">
          <section className="min-w-0">
            <p className="report-eyebrow mb-3 text-[10px] font-semibold uppercase tracking-[0.2em]">
              Corridor Hills Maintenance System
            </p>
            <h1 className="font-display text-3xl leading-tight font-bold sm:text-4xl xl:text-[42px]">
              Report a maintenance
              <br />
              <span className="text-accent-foreground">problem</span>
            </h1>
            <p className="report-soft mt-4 max-w-lg text-sm leading-7">
              Submit a maintenance issue for staff review. Keep the report reference for follow-up.
            </p>

            <ol aria-label="Reporting progress" className="my-7 flex items-center gap-2 sm:gap-3">
              {["Your details", "Describe problem", "Report reference"].map((label, index) => (
                <li
                  key={label}
                  aria-current={step === index + 1 ? "step" : undefined}
                  className="flex min-w-0 flex-1 items-center gap-2"
                >
                  <span
                    className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full border text-sm ${step >= index + 1 ? "border-accent bg-accent text-accent-foreground" : "border-border report-soft"}`}
                  >
                    {step > index + 1 ? <CheckCircle2 className="h-4 w-4" /> : index + 1}
                  </span>
                  <span
                    className={`text-[10px] sm:text-xs ${step === index + 1 ? "font-semibold" : "report-soft"}`}
                  >
                    {label}
                  </span>
                  {index < 2 && (
                    <span
                      className={`hidden h-px min-w-3 flex-1 sm:block ${step > index + 1 ? "bg-accent" : "bg-border"}`}
                    />
                  )}
                </li>
              ))}
            </ol>

            <div
              key={step}
              className="report-form rounded-lg border border-input bg-card p-5 text-card-foreground sm:p-7"
            >
              <div className="mb-6 flex items-start gap-4">
                <span className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full bg-secondary">
                  {reference ? (
                    <CheckCircle2 className="h-7 w-7 text-accent-foreground" />
                  ) : claim ? (
                    <Wrench className="h-6 w-6" />
                  ) : (
                    <UserRound className="h-6 w-6" />
                  )}
                </span>
                <div className="min-w-0">
                  <p className="mb-1 text-xs font-semibold text-accent-foreground">
                    Step {step} of 3
                  </p>
                  <h2 className="font-display text-xl leading-snug font-bold sm:text-2xl">
                    {reference
                      ? "Problem reported"
                      : claim
                        ? "Describe your problem"
                        : "Your student and room details"}
                  </h2>
                  <p className="mt-3 text-xs leading-6 text-muted-foreground">
                    {reference
                      ? "Your report has been sent to the maintenance team. Keep this reference number."
                      : claim
                        ? "Tell us what needs attention. Staff will review the details you supplied."
                        : "All four fields are required. The details are unverified and are not checked against student or room records."}
                  </p>
                </div>
              </div>

              {reference ? (
                <div className="space-y-5 text-center">
                  <p className="break-all rounded-md bg-secondary py-4 font-mono text-2xl font-semibold">
                    {reference}
                  </p>
                  <p className="text-sm text-muted-foreground">
                    Your student and room details are unverified and are not linked to a student
                    account. Use this reference to check the report status or contact Management.
                  </p>
                  <div className="grid gap-2">
                    <Button asChild className="w-full">
                      <Link to="/track">Track this report</Link>
                    </Button>
                    <Button asChild variant="ghost" className="w-full">
                      <Link to="/">Back to home</Link>
                    </Button>
                  </div>
                </div>
              ) : !claim ? (
                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    if (!busy) continueToReport();
                  }}
                  className="space-y-5"
                >
                  <div className="space-y-2">
                    <Label htmlFor="studentNumber" className="text-xs font-semibold">
                      Student number
                    </Label>
                    <Input
                      id="studentNumber"
                      autoComplete="off"
                      maxLength={32}
                      required
                      placeholder="Enter your student number"
                      className="h-11"
                      value={details.studentNumber}
                      onChange={(e) =>
                        setDetails((current) => ({ ...current, studentNumber: e.target.value }))
                      }
                    />
                  </div>
                  <div className="space-y-2">
                    <Label htmlFor="roomNumber">Room number</Label>
                    <Input
                      id="roomNumber"
                      autoComplete="off"
                      maxLength={40}
                      required
                      placeholder="Enter your room number"
                      className="h-11"
                      value={details.roomNumber}
                      onChange={(e) =>
                        setDetails((current) => ({ ...current, roomNumber: e.target.value }))
                      }
                    />
                  </div>
                  <div className="grid gap-4 sm:grid-cols-2">
                    <div className="space-y-2">
                      <Label htmlFor="firstName">First name</Label>
                      <Input
                        id="firstName"
                        autoComplete="given-name"
                        maxLength={80}
                        required
                        className="h-11"
                        value={details.firstName}
                        onChange={(e) =>
                          setDetails((current) => ({ ...current, firstName: e.target.value }))
                        }
                      />
                    </div>
                    <div className="space-y-2">
                      <Label htmlFor="surname">Surname</Label>
                      <Input
                        id="surname"
                        autoComplete="family-name"
                        maxLength={80}
                        required
                        className="h-11"
                        value={details.surname}
                        onChange={(e) =>
                          setDetails((current) => ({ ...current, surname: e.target.value }))
                        }
                      />
                    </div>
                  </div>
                  <p className="flex items-start gap-2 text-[10px] leading-5 text-muted-foreground">
                    <Info className="mt-0.5 h-4 w-4 shrink-0" />
                    Student and room details are treated as unverified claims. They do not prove
                    identity or provide access to private student information.
                  </p>
                  <Button type="submit" className="h-11 w-full" disabled={busy}>
                    Continue
                    <ArrowRight />
                  </Button>
                  <Button asChild variant="ghost" className="w-full text-muted-foreground">
                    <Link to="/">
                      <ArrowLeft />
                      Back
                    </Link>
                  </Button>
                </form>
              ) : (
                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    if (!busy) void submitReport();
                  }}
                  className="space-y-5"
                >
                  <div className="flex items-start gap-2 rounded-md bg-secondary p-3 text-xs leading-5">
                    <Info className="mt-0.5 h-4 w-4 shrink-0 text-accent-foreground" />
                    <span>
                      {claim.firstName} {claim.surname} · Student number {claim.studentNumber} ·
                      Room {claim.roomNumber} (all details unverified)
                    </span>
                  </div>
                  <div className="space-y-2">
                    <Label htmlFor="problemCategory">Problem category</Label>
                    <Select
                      value={category}
                      onValueChange={(v) => setCategory(v as ProblemCategory)}
                    >
                      <SelectTrigger id="problemCategory" className="h-11">
                        <SelectValue placeholder="Choose a category" />
                      </SelectTrigger>
                      <SelectContent>
                        {PROBLEM_CATEGORIES.map((c) => (
                          <SelectItem key={c.value} value={c.value}>
                            <span className="font-medium">{c.value}</span>
                            <span className="block text-xs text-muted-foreground">
                              {c.examples}
                            </span>
                          </SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  </div>
                  <div className="space-y-2">
                    <Label htmlFor="description">Describe the problem</Label>
                    <Textarea
                      id="description"
                      rows={4}
                      placeholder="e.g. The tap in the kitchenette keeps dripping and the cupboard underneath is getting wet."
                      value={description}
                      onChange={(e) => setDescription(e.target.value)}
                    />
                  </div>
                  <div className="space-y-2">
                    <Label htmlFor="reportPhoto">Photo (optional)</Label>
                    <Input
                      id="reportPhoto"
                      type="file"
                      accept="image/jpeg,image/png,image/webp"
                      onChange={(e) => {
                        const f = e.target.files?.[0] ?? null;
                        if (
                          f &&
                          (!["image/jpeg", "image/png", "image/webp"].includes(f.type) ||
                            f.size > 8 * 1024 * 1024)
                        ) {
                          toast.error("Choose a JPEG, PNG or WebP photo under 8 MB.");
                          e.target.value = "";
                          return;
                        }
                        setPhoto(f);
                      }}
                    />
                  </div>
                  <Button
                    type="submit"
                    className="h-11 w-full"
                    disabled={busy || !category || description.trim().length < 10}
                  >
                    {busy ? <Loader2 className="animate-spin" /> : <Send />}Submit report
                  </Button>
                </form>
              )}
            </div>
          </section>

          <aside
            aria-label="Corridor Hills residence"
            className="relative isolate min-h-[610px] overflow-hidden rounded-lg border border-border lg:min-h-[650px]"
          >
            <img
              src={residencePhoto}
              alt="Corridor Hills residence buildings overlooking the teal sports court"
              className="absolute inset-0 -z-20 h-full w-full object-cover object-[60%_center]"
            />
            <div className="report-photo-shade absolute inset-0 -z-10" />
            <div className="flex min-h-[610px] flex-col justify-between p-5 lg:min-h-[650px]">
              <div className="report-photo-copy">
                <p className="text-[10px] font-semibold uppercase tracking-[0.2em]">
                  Corridor Hills Residence
                </p>
                <h2 className="mt-3 font-display text-xl leading-8 font-semibold uppercase tracking-[0.15em]">
                  A better living
                  <br />
                  environment
                </h2>
                <p className="mt-3 text-sm">Well-maintained. Safe. Always.</p>
              </div>
              <div className="mt-28 space-y-3">
                {[
                  {
                    title: "Quick reporting",
                    copy: "Log issues in minutes, from your room.",
                    icon: Zap,
                    color: "bg-accent",
                    action: () =>
                      document.getElementById(claim ? "description" : "studentNumber")?.focus(),
                  },
                  {
                    title: "Keep your reference",
                    copy: "Contact Management with it for a status update.",
                    icon: Eye,
                    color: "bg-primary",
                    link: true,
                  },
                  {
                    title: "Direct to the right technician",
                    copy: "Your issue goes to the right team based on the type of problem.",
                    icon: Wrench,
                    color: "report-specialist-icon",
                    action: () => setPanel("help"),
                  },
                ].map(({ title, copy, icon: Icon, color, link, action }) => {
                  const content = (
                    <>
                      <span
                        className={`flex h-11 w-11 shrink-0 items-center justify-center rounded-full text-primary-foreground ${color}`}
                      >
                        <Icon className="h-6 w-6" />
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="block text-xs font-bold">{title}</span>
                        <span className="mt-1 block text-[10px] leading-4 text-muted-foreground">
                          {copy}
                        </span>
                      </span>
                      <ChevronRight className="text-muted-foreground" />
                    </>
                  );
                  return (
                    <Button
                      key={title}
                      onClick={action}
                      asChild={Boolean(link)}
                      variant="secondary"
                      className="h-auto min-h-20 w-full justify-start gap-3 rounded-md border border-input bg-card px-3 py-3 text-left whitespace-normal text-card-foreground hover:bg-secondary"
                    >
                      {link ? <Link to="/track">{content}</Link> : content}
                    </Button>
                  );
                })}
              </div>
            </div>
          </aside>
        </main>
      </div>
      <Dialog
        open={panel !== null}
        onOpenChange={(open) => {
          if (!open) setPanel(null);
        }}
      >
        <DialogContent>
          <DialogHeader>
            <DialogTitle>
              {panel === "contact" ? "Contact Management" : "Reporting help"}
            </DialogTitle>
            <DialogDescription>
              {panel === "contact"
                ? "For report updates or residence questions, contact the Corridor Hills residence office."
                : "Enter your student and room details, choose a category and describe the problem. All supplied details are unverified."}
            </DialogDescription>
          </DialogHeader>
          <p className="text-sm leading-6 text-muted-foreground">
            {panel === "contact"
              ? "For private report history, use a previously verified student account. A student number alone cannot provide access."
              : "Management assigns the appropriate technician. Your report reference can be used to check its status."}
          </p>
          <Button asChild>
            <Link to="/track">
              My Requests
              <ArrowRight />
            </Link>
          </Button>
        </DialogContent>
      </Dialog>
    </div>
  );
}

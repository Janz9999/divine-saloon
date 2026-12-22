// functions/index.js
//
// Stripe payments for booking deposits (GBP), plus in-app account deletion.
//
// Money flow: these functions use the salon's OWN Stripe account (the
// manager's), so every payment lands in that account's balance and Stripe
// pays it out automatically to the business bank account set in
// Stripe Dashboard → Settings → Payouts.
//
// Payment flow (app uses flutter_stripe's Payment Sheet):
//  1. App → createBookingPaymentIntent: the server validates the booking,
//     fixes the amount (£10 deposit, in pence) and currency (gbp), records a
//     `payments/{id}` doc as "pending" and returns the PaymentIntent's
//     clientSecret. No booking exists yet.
//  2. App shows the Payment Sheet. Card details go straight to Stripe.
//  3. App → confirmBookingPayment: the server asks STRIPE whether the
//     PaymentIntent succeeded (the app's word is never trusted) and only then
//     creates `bookings/{BK-xxxxx}`.
//  4. Stripe → stripeWebhook (payment_intent.succeeded): does the same as
//     step 3, so the booking is still created if the app was closed right
//     after paying. Steps 3 and 4 are idempotent — never a double booking.
//  If the customer cancels: App → cancelBookingPayment cancels the
//  PaymentIntent so it can never be charged later. Abandoned ones are swept up
//  hourly by cleanupAbandonedPayments.
//
// Security:
//  • The Stripe secret key and webhook secret are Firebase secrets — never in the app:
//      firebase functions:secrets:set STRIPE_SECRET_KEY
//      firebase functions:secrets:set STRIPE_WEBHOOK_SECRET
//  • The amount and currency are set HERE; whatever the app sends is only checked against them.
//  • Firestore rules forbid the app from creating bookings or payments.

const { onCall, onRequest, HttpsError } = require("firebase-functions/v2/https");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentWritten } = require("firebase-functions/v2/firestore");
const { setGlobalOptions } = require("firebase-functions/v2");
const { defineSecret } = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue, Timestamp } = require("firebase-admin/firestore");
const { getAuth } = require("firebase-admin/auth");
const { getStorage, getDownloadURL } = require("firebase-admin/storage");
const Stripe = require("stripe");

initializeApp();
const db = getFirestore();

const REGION = "europe-west2"; // London
setGlobalOptions({ region: REGION, maxInstances: 10 });

const STRIPE_SECRET_KEY = defineSecret("STRIPE_SECRET_KEY");
const STRIPE_WEBHOOK_SECRET = defineSecret("STRIPE_WEBHOOK_SECRET");

// Booking deposit, in pence. Keep in sync with the app's "Book Now £10" label
// (lib/customer/treatment_booking_screen.dart → _depositAmount).
const DEPOSIT_PENCE = 1000;
const CURRENCY = "gbp";
const SALON_TIME_ZONE = "Europe/London";

// PaymentIntent states in which it can still be cancelled (i.e. not paid).
const CANCELLABLE = new Set([
  "requires_payment_method",
  "requires_confirmation",
  "requires_action",
  "requires_capture",
]);

const stripeClient = () => new Stripe(STRIPE_SECRET_KEY.value());

function requireString(data, key, max) {
  const v = data?.[key];
  if (typeof v !== "string" || v.trim().length === 0 || v.length > max) {
    throw new HttpsError("invalid-argument", `Missing or invalid "${key}".`);
  }
  return v.trim();
}

/** Today's date in the salon's time zone, as YYYY-MM-DD. */
function todayInLondon() {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: SALON_TIME_ZONE,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
}

/** Loads payments/{id} and checks it belongs to the caller. */
async function ownedPayment(request) {
  if (!request.auth) throw new HttpsError("unauthenticated", "Please log in.");
  const paymentId = requireString(request.data, "paymentId", 64);
  const ref = db.collection("payments").doc(paymentId);
  const snap = await ref.get();
  if (!snap.exists || snap.get("uid") !== request.auth.uid) {
    throw new HttpsError("not-found", "Payment not found.");
  }
  return { paymentId, ref, snap };
}

/** "Visa ending in 4242" / "Apple Pay" / "Google Pay" / "Card". */
function paymentMethodLabel(pi) {
  const card = pi.latest_charge?.payment_method_details?.card;
  if (!card) return "Card";
  if (card.wallet?.type === "apple_pay") return "Apple Pay";
  if (card.wallet?.type === "google_pay") return "Google Pay";
  const brand = card.brand === "amex" ? "Amex" : card.brand.charAt(0).toUpperCase() + card.brand.slice(1);
  return `${brand} ending in ${card.last4}`;
}

// ─────────────────────────────────────────────────────────────
// 1. App → create a PaymentIntent for the £10 deposit.
// ─────────────────────────────────────────────────────────────
exports.createBookingPaymentIntent = onCall(
  { secrets: [STRIPE_SECRET_KEY] },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please log in to pay.");
    }
    const uid = request.auth.uid;
    const data = request.data || {};

    // Email/password customers must have verified their email (the app
    // enforces this too; this stops anyone bypassing the app).
    const token = request.auth.token;
    if (token.firebase?.sign_in_provider === "password" && token.email_verified !== true) {
      throw new HttpsError("permission-denied", "Please verify your email address before booking.");
    }

    const serviceName = requireString(data, "serviceName", 120);
    const date = requireString(data, "date", 10); // YYYY-MM-DD
    const time = requireString(data, "time", 5); // HH:MM
    const phone = requireString(data, "phone", 30);
    const customerName = typeof data.customerName === "string" ? data.customerName.trim().slice(0, 80) : "";
    const servicePrice = Number.isInteger(data.servicePrice) && data.servicePrice >= 0 ? data.servicePrice : null;

    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) {
      throw new HttpsError("invalid-argument", "Invalid date or time.");
    }
    if (date < todayInLondon()) {
      throw new HttpsError("invalid-argument", "That date has already passed.");
    }

    // The server decides the price. If the app sent an amount / currency,
    // it must match — a mismatch means an out-of-date app or tampering.
    if (data.currency !== undefined && String(data.currency).toLowerCase() !== CURRENCY) {
      throw new HttpsError("invalid-argument", "Payments are only taken in GBP.");
    }
    if (data.amount !== undefined && data.amount !== DEPOSIT_PENCE) {
      throw new HttpsError(
        "failed-precondition",
        "The deposit amount has changed. Please update the app and try again.",
      );
    }

    // Optional chosen specialist — must be a current, active worker.
    let workerId = null;
    let workerName = null;
    if (data.workerId !== undefined && data.workerId !== null) {
      const id = requireString(data, "workerId", 128);
      const spec = await db.collection("specialists").doc(id).get();
      if (!spec.exists || spec.get("active") !== true) {
        throw new HttpsError(
          "failed-precondition",
          "That specialist isn't available any more. Please choose another.",
        );
      }
      workerId = id;
      workerName = spec.get("name") || "";
    }

    const paymentRef = db.collection("payments").doc();
    await paymentRef.set({
      uid,
      status: "pending",
      workerId,
      workerName,
      specialistId: workerId,
      specialistName: workerName ?? "Any available specialist",
      amount: DEPOSIT_PENCE,
      currency: CURRENCY,
      serviceName,
      servicePrice,
      date,
      time,
      phone,
      customerName,
      createdAt: FieldValue.serverTimestamp(),
    });

    try {
      const stripe = stripeClient();
      const intent = await stripe.paymentIntents.create(
        {
          amount: DEPOSIT_PENCE,
          currency: CURRENCY,
          // Cards, Apple Pay and Google Pay — all in-app, no browser redirects.
          automatic_payment_methods: { enabled: true, allow_redirects: "never" },
          description: `Deposit: ${serviceName} on ${date} ${time}`,
          receipt_email: request.auth.token.email || undefined,
          metadata: { paymentId: paymentRef.id, uid },
        },
        { idempotencyKey: `booking-deposit-${paymentRef.id}` },
      );

      await paymentRef.update({ paymentIntentId: intent.id });
      return {
        paymentId: paymentRef.id,
        paymentIntentId: intent.id,
        clientSecret: intent.client_secret,
        amount: intent.amount,
        currency: intent.currency,
      };
    } catch (err) {
      logger.error("Could not create PaymentIntent", err);
      await paymentRef.update({ status: "failed" }).catch(() => {});
      throw new HttpsError("unavailable", "Could not start the payment. Please try again.");
    }
  },
);

// ─────────────────────────────────────────────────────────────
// 2. App → "the Payment Sheet says it's paid". Checked with Stripe,
//    then the booking is created. Returns { status, bookingRef? }.
// ─────────────────────────────────────────────────────────────
exports.confirmBookingPayment = onCall(
  { secrets: [STRIPE_SECRET_KEY] },
  async (request) => {
    const { paymentId, snap } = await ownedPayment(request);
    if (snap.get("bookingRef")) {
      return { status: "paid", bookingRef: snap.get("bookingRef") };
    }
    const intentId = snap.get("paymentIntentId");
    if (!intentId) throw new HttpsError("failed-precondition", "Payment was never started.");

    const stripe = stripeClient();
    const pi = await stripe.paymentIntents.retrieve(intentId, { expand: ["latest_charge"] });

    if (pi.status === "succeeded") {
      const bookingRef = await createBookingForPayment(paymentId, pi);
      if (!bookingRef) {
        throw new HttpsError(
          "internal",
          "Your payment needs checking by the salon. Please contact them — you won't be charged twice.",
        );
      }
      return { status: "paid", bookingRef };
    }
    // e.g. "processing" — the webhook will finish it when Stripe settles.
    return { status: pi.status };
  },
);

// ─────────────────────────────────────────────────────────────
// 3. App → customer closed the Payment Sheet / left the screen.
//    Cancels the PaymentIntent so it can never be charged without a booking.
// ─────────────────────────────────────────────────────────────
exports.cancelBookingPayment = onCall(
  { secrets: [STRIPE_SECRET_KEY] },
  async (request) => {
    const { paymentId, ref, snap } = await ownedPayment(request);
    if (snap.get("status") !== "pending") return { status: snap.get("status") };

    const intentId = snap.get("paymentIntentId");
    if (intentId) {
      const result = await cancelIntentIfUnpaid(stripeClient(), intentId);
      if (result === "succeeded") {
        // Paid after all — make sure the booking exists.
        const pi = await stripeClient().paymentIntents.retrieve(intentId, { expand: ["latest_charge"] });
        const bookingRef = await createBookingForPayment(paymentId, pi);
        return { status: "paid", bookingRef };
      }
      if (result === "processing") return { status: "processing" };
    }
    await markPaymentIf(ref, "pending", { status: "cancelled" });
    return { status: "cancelled" };
  },
);

/** Cancels a PaymentIntent unless it's already paid. Returns its final status. */
async function cancelIntentIfUnpaid(stripe, intentId) {
  const pi = await stripe.paymentIntents.retrieve(intentId);
  if (CANCELLABLE.has(pi.status)) {
    try {
      const cancelled = await stripe.paymentIntents.cancel(intentId, {
        cancellation_reason: "abandoned",
      });
      return cancelled.status;
    } catch (err) {
      // Lost a race with the customer paying — re-check.
      const again = await stripe.paymentIntents.retrieve(intentId);
      return again.status;
    }
  }
  return pi.status;
}

async function markPaymentIf(ref, expectedStatus, update) {
  await db.runTransaction(async (tx) => {
    const s = await tx.get(ref);
    if (s.exists && s.get("status") === expectedStatus) tx.update(ref, update);
  });
}

// ─────────────────────────────────────────────────────────────
// 4. Stripe → signed webhook. Backup path that creates the booking even if
//    the app never called confirmBookingPayment (closed, crashed, offline).
//    Stripe Dashboard → Developers → Webhooks → endpoint .../stripeWebhook,
//    events: payment_intent.succeeded, payment_intent.payment_failed,
//            payment_intent.canceled
// ─────────────────────────────────────────────────────────────
exports.stripeWebhook = onRequest(
  { secrets: [STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET] },
  async (req, res) => {
    const stripe = stripeClient();
    let event;
    try {
      event = stripe.webhooks.constructEvent(
        req.rawBody,
        req.headers["stripe-signature"],
        STRIPE_WEBHOOK_SECRET.value(),
      );
    } catch (err) {
      logger.warn("Webhook signature check failed", err.message);
      res.status(400).send("Bad signature");
      return;
    }

    try {
      const obj = event.data.object;
      const paymentId = obj?.metadata?.paymentId;

      if (paymentId && event.type === "payment_intent.succeeded") {
        const pi = await stripe.paymentIntents.retrieve(obj.id, { expand: ["latest_charge"] });
        await createBookingForPayment(paymentId, pi);
      } else if (paymentId && event.type === "payment_intent.canceled") {
        await markPaymentIf(db.collection("payments").doc(paymentId), "pending", { status: "cancelled" });
      } else if (paymentId && event.type === "payment_intent.payment_failed") {
        // The customer can retry in the same sheet; just note it.
        logger.info(`Payment attempt failed for ${paymentId}`, obj.last_payment_error?.code);
      }
      res.json({ received: true });
    } catch (err) {
      logger.error("Webhook handling failed", err);
      res.status(500).send("Webhook error"); // Stripe will retry
    }
  },
);

// ─────────────────────────────────────────────────────────────
// 5. Hourly: cancel PaymentIntents left unpaid for over an hour (app killed
//    while the sheet was open, etc.), so nothing can be charged later.
// ─────────────────────────────────────────────────────────────
exports.cleanupAbandonedPayments = onSchedule(
  { schedule: "every 60 minutes", secrets: [STRIPE_SECRET_KEY] },
  async () => {
    const cutoff = Date.now() - 60 * 60 * 1000;
    const pending = await db.collection("payments").where("status", "==", "pending").limit(200).get();
    const stripe = stripeClient();
    for (const doc of pending.docs) {
      const created = doc.get("createdAt");
      if (!created || created.toMillis() > cutoff) continue;
      const intentId = doc.get("paymentIntentId");
      try {
        if (!intentId) {
          await markPaymentIf(doc.ref, "pending", { status: "failed" });
          continue;
        }
        const status = await cancelIntentIfUnpaid(stripe, intentId);
        if (status === "succeeded") {
          const pi = await stripe.paymentIntents.retrieve(intentId, { expand: ["latest_charge"] });
          await createBookingForPayment(doc.id, pi);
        } else if (status === "canceled") {
          await markPaymentIf(doc.ref, "pending", { status: "cancelled" });
        }
      } catch (err) {
        logger.warn(`Cleanup failed for payment ${doc.id}`, err.message);
      }
    }
  },
);

// ─────────────────────────────────────────────────────────────
// Turn a succeeded PaymentIntent into a booking (plus the manager's alerts).
// Runs in a transaction and does nothing if the booking already exists, so
// the app, the webhook and Stripe retries can never double-book.
// Returns the booking reference, or null if the payment didn't match.
// ─────────────────────────────────────────────────────────────
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const FIRST_BOOKING_NUMBER = 10482;

function money(pence) {
  const pounds = pence / 100;
  return Number.isInteger(pounds) ? `£${pounds}` : `£${pounds.toFixed(2)}`;
}

/** Stripe's hosted receipt URL for the charge, or null. Only https stripe.com links. */
function stripeReceiptUrl(pi) {
  const url = pi.latest_charge?.receipt_url;
  if (typeof url !== "string") return null;
  try {
    const u = new URL(url);
    return u.protocol === "https:" && (u.hostname === "stripe.com" || u.hostname.endsWith(".stripe.com"))
      ? url
      : null;
  } catch (_) {
    return null;
  }
}

async function createBookingForPayment(paymentId, pi) {
  const paymentRef = db.collection("payments").doc(paymentId);
  const counterRef = db.collection("counters").doc("bookings");
  const methodLabel = paymentMethodLabel(pi);

  return db.runTransaction(async (tx) => {
    const paymentSnap = await tx.get(paymentRef);
    if (!paymentSnap.exists) throw new Error(`Payment ${paymentId} not found`);
    const existing = paymentSnap.get("bookingRef");
    if (existing) return existing; // already handled

    const p = paymentSnap.data();

    // Never create a booking for a payment that doesn't match what we asked for.
    const amountPaid = pi.amount_received ?? pi.amount;
    if (
      pi.status !== "succeeded" ||
      pi.currency !== CURRENCY ||
      amountPaid !== p.amount ||
      (p.paymentIntentId && p.paymentIntentId !== pi.id)
    ) {
      logger.error(`Payment ${paymentId} does not match PaymentIntent ${pi.id}`, {
        status: pi.status,
        currency: pi.currency,
        amountPaid,
        expected: p.amount,
      });
      tx.update(paymentRef, { status: "needs_review", paymentIntentId: pi.id });
      return null;
    }

    const counterSnap = await tx.get(counterRef);
    const number = counterSnap.exists ? counterSnap.get("next") : FIRST_BOOKING_NUMBER;
    const reference = `BK-${number}`;

    const customerName = p.customerName || "Guest";
    const [, mm, dd] = p.date.split("-").map(Number);
    const when = `${dd} ${MONTHS[mm - 1]} · ${p.time}`;
    const now = FieldValue.serverTimestamp();

    tx.set(counterRef, { next: number + 1 }, { merge: true });

    tx.set(db.collection("bookings").doc(reference), {
      customerUid: p.uid,
      customerName,
      customerPhone: p.phone || "",
      serviceName: p.serviceName,
      servicePrice: p.servicePrice ?? null,
      depositPaid: amountPaid / 100, // pounds (shown in the app)
      date: p.date,
      time: p.time,
      paymentMethod: methodLabel,
      paymentId,
      workerId: p.workerId ?? null, // chosen specialist (null = any)
      workerName: p.workerName ?? null,
      specialistId: p.workerId ?? null,
      specialistName: p.workerName || "Any available specialist",
      // Payment record
      paymentStatus: "paid",
      paymentIntentId: pi.id,
      amountPaid, // pence (Stripe's smallest currency unit)
      currency: CURRENCY,
      // Stripe's hosted receipt (latest_charge is expanded by every caller).
      receiptUrl: stripeReceiptUrl(pi),
      status: "pending", // waiting for the salon to accept
      createdAt: now,
      doneBy: "",
      doneNotes: "",
    });

    tx.set(db.collection("activity").doc(), {
      kind: "payment",
      title: "Payment received",
      subtitle: `${money(amountPaid)} deposit · ${p.serviceName} for ${customerName}`,
      at: now,
      bookingRef: reference,
      read: false,
    });
    tx.set(db.collection("activity").doc(), {
      kind: "request",
      title: "Booking request",
      subtitle: `${p.serviceName} · ${when}`,
      at: now,
      bookingRef: reference,
      read: false,
    });

    tx.update(paymentRef, {
      status: "paid",
      amountPaid,
      paymentIntentId: pi.id,
      methodLabel,
      bookingRef: reference,
      paidAt: now,
    });
    return reference;
  });
}

// ─────────────────────────────────────────────────────────────
// 6. App → delete the signed-in customer's account (App Store 5.1.1(v) /
//    Google Play account-deletion requirement).
//
//  • Deletes: Firebase Auth user, users/{uid}, profile photo, messages.
//  • Cancels: upcoming bookings (the salon gets an alert) and any unpaid
//    PaymentIntents.
//  • Keeps, anonymised: past bookings and payment records — amount, date and
//    Stripe IDs only — because UK law requires keeping financial records.
//    Name and phone number are removed.
// ─────────────────────────────────────────────────────────────
exports.deleteAccount = onCall(
  { secrets: [STRIPE_SECRET_KEY] },
  async (request) => {
    if (!request.auth) throw new HttpsError("unauthenticated", "Please log in.");
    const uid = request.auth.uid;

    const userRef = db.collection("users").doc(uid);
    const userSnap = await userRef.get();
    const role = userSnap.get("role");
    if (role === "manager" || role === "worker") {
      throw new HttpsError(
        "failed-precondition",
        "Staff accounts are removed by the salon owner. Please contact the salon.",
      );
    }

    const writer = db.bulkWriter();
    const now = FieldValue.serverTimestamp();
    const today = todayInLondon();

    // Unpaid payments: cancel in Stripe so they can't be charged later.
    const payments = await db.collection("payments").where("uid", "==", uid).get();
    const stripe = stripeClient();
    for (const doc of payments.docs) {
      const intentId = doc.get("paymentIntentId");
      if (doc.get("status") === "pending" && intentId) {
        try {
          await cancelIntentIfUnpaid(stripe, intentId);
        } catch (err) {
          logger.warn(`Could not cancel ${intentId} during account deletion`, err.message);
        }
      }
      writer.update(doc.ref, {
        uid: "",
        phone: "",
        customerName: "",
        ...(doc.get("status") === "pending" ? { status: "cancelled" } : {}),
        accountDeletedAt: now,
      });
    }

    // Bookings: cancel upcoming ones, anonymise all.
    const bookings = await db.collection("bookings").where("customerUid", "==", uid).get();
    for (const doc of bookings.docs) {
      const b = doc.data();
      const upcoming = ["pending", "confirmed"].includes(b.status) && b.date >= today && !b.doneAt;
      writer.update(doc.ref, {
        customerUid: "",
        customerName: "Deleted customer",
        customerPhone: "",
        ...(upcoming ? { status: "cancelled" } : {}),
        accountDeletedAt: now,
      });
      if (upcoming) {
        writer.create(db.collection("activity").doc(), {
          kind: "cancelled",
          title: "Booking canceled",
          subtitle: `${b.serviceName} · ${b.date} ${b.time} (customer deleted their account)`,
          at: Timestamp.now(),
          bookingRef: doc.id,
          read: false,
        });
      }
    }

    const messages = await db.collection("messages").where("customerUid", "==", uid).get();
    for (const doc of messages.docs) writer.delete(doc.ref);

    writer.delete(userRef);
    await writer.close();

    try {
      await getStorage().bucket().file(`profilePhotos/${uid}`).delete({ ignoreNotFound: true });
    } catch (err) {
      logger.warn("Could not delete profile photo", err.message);
    }

    await getAuth().deleteUser(uid);
    logger.info(`Deleted account ${uid}`);
    return { deleted: true };
  },
);

// ─────────────────────────────────────────────────────────────
// 7. Public specialist profiles. Customers can't read users/{uid} (it holds
//    private details), so each worker's PUBLIC fields are copied to
//    specialists/{uid}: name, position, bio, skills and a photo URL.
//    A manager with worksAsSpecialist: true is published too.
//    Runs on every users/{uid} change; removes the entry when someone stops
//    being a worker or their profile is deleted. Region matches the
//    Firestore database (eur3 multi-region → europe-west1).
// ─────────────────────────────────────────────────────────────
exports.syncSpecialistProfile = onDocumentWritten(
  { document: "users/{uid}", region: "europe-west1" },
  async (event) => {
    const uid = event.params.uid;
    const before = event.data?.before?.data();
    const after = event.data?.after?.data();
    const ref = db.collection("specialists").doc(uid);

    // Workers, plus a manager who also takes bookings (worksAsSpecialist).
    // The role check matters: anyone can set worksAsSpecialist on their own
    // profile, but only staff roles are ever published.
    const isSpecialist = (d) =>
      d?.role === "worker" ||
      (d?.role === "manager" && d?.worksAsSpecialist === true);

    if (!isSpecialist(after)) {
      if (isSpecialist(before)) await ref.delete();
      return; // customers / other managers: nothing to publish
    }

    // Photo: a download URL for profilePhotos/{uid}, refreshed only when the
    // worker uploads a new one (photoVersion changes).
    const photoVersion = after.photoVersion ?? null;
    let photoUrl = null;
    if (photoVersion) {
      const existing = await ref.get();
      if (existing.exists && existing.get("photoVersion") === photoVersion) {
        photoUrl = existing.get("photoUrl") ?? null;
      } else {
        try {
          photoUrl = await getDownloadURL(getStorage().bucket().file(`profilePhotos/${uid}`));
        } catch (err) {
          logger.warn(`No profile photo for worker ${uid}`, err.message);
        }
      }
    }

    const str = (v, max) => (typeof v === "string" ? v.trim().slice(0, max) : "");
    await ref.set({
      name: str(after.name, 80) || "Specialist",
      position: str(after.position, 60),
      bio: str(after.bio, 600),
      skills: str(after.skills, 300),
      photoUrl,
      photoVersion,
      active: after.active !== false, // set active: false on users/{uid} to hide someone
      updatedAt: FieldValue.serverTimestamp(),
    });
  },
);

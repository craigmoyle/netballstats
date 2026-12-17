(function () {
  const renderedAt = Date.now();

  function getUi() {
    return window.NetballStatsUI || {};
  }

  async function submitFeedback(form, statusElement, submitButton) {
    const { postJson, showStatusBanner } = getUi();
    const category = form.category.value;
    const message = form.message.value.trim();
    const websiteUrl = form.website_url.value;

    if (message.length < 10) {
      showStatusBanner(statusElement, "Add at least 10 characters so the note has enough context.", "error");
      return;
    }

    submitButton.disabled = true;
    showStatusBanner(statusElement, "Sending your note…", "loading", { kicker: "Feedback desk" });

    try {
      await postJson("/feedback", {
        category,
        message,
        website_url: websiteUrl,
        // Soft bot signal only — server may soft-reject if submitted too quickly.
        rendered_at: renderedAt
      });

      form.reset();
      form.category.value = "idea";
      showStatusBanner(
        statusElement,
        "Thanks — your note is in. Feature ideas and data questions help set what gets built next.",
        "success",
        { autoHideMs: 8000 }
      );

      if (window.NetballStatsTelemetry?.trackEvent) {
        window.NetballStatsTelemetry.trackEvent("feedback_submitted", {
          category,
          message_length_bucket: String(message.length <= 50
            ? "short"
            : message.length <= 200
              ? "medium"
              : "long")
        });
      }
    } catch (error) {
      const statusMessage = error?.status === 429
        ? (error.message || "Too many notes sent recently. Try again in an hour.")
        : error?.status
          ? (error.message || "Could not send that note. Check the fields and try again.")
          : error?.message === "The request timed out."
            ? "The feedback desk took too long to respond. Try again."
            : "Could not reach the feedback desk. Check your connection and try again.";
      showStatusBanner(statusElement, statusMessage, "error");
    } finally {
      submitButton.disabled = false;
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    const form = document.getElementById("ideas-form");
    const statusElement = document.getElementById("ideas-status");
    const submitButton = document.getElementById("ideas-submit");

    if (!form || !statusElement || !submitButton) {
      return;
    }

    form.addEventListener("submit", (event) => {
      event.preventDefault();
      void submitFeedback(form, statusElement, submitButton);
    });
  });
})();

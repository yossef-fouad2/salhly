# Salahly: Help Customers Describe a Repair

**Recommendation:** Use AI to help a customer explain what they noticed, not to guess what part is broken. This matches the TM471-A objective of suggesting a service category and drafting a request. The existing Arabic/English request form already supports it. The prototype task is to demonstrate and evaluate that flow, not to build another chatbot.

## Demo

1. Use an air conditioner as the example. The customer writes, in Egyptian Arabic or English, "The AC turns on but doesn't cool." With permission, they share this text and one selected photo of the indoor unit. Use a staged photo without people, addresses or contact details.
2. Show the suggested service (air conditioning), editable description and any useful follow-up question. An illustrative question is "Is air coming out of the indoor unit?" If the customer knows the answer, they can add it to the draft. The current form shows suggested questions; it is not a chat. Do not script an invented fault or promise that the model will return particular words.
3. Show the customer choosing **Use this draft**, editing the text and deciding separately whether to post. The assistant must not set a price, choose a provider or book a visit. Leave matching, quotes and diagnosis to their existing rules or the technician, as appropriate.

## Check the Result

- Prepare eight staged examples across ACs and washing machines, four in Arabic and four in English. Include an unclear photo and a case where the right service cannot be determined. List the expected service (or unknown) and the facts supplied before running the examples.
- Compare the ordinary form, a short fixed checklist and the AI draft using the same evidence. Record the number of correct service suggestions, supplied facts retained and invented facts in each; report failures too. Show one side-by-side example and the counts. These are results for the examples, not a diagnostic accuracy claim.
- Technician feedback is optional, not a prerequisite. Without it, report what the drafts got right or wrong, not that they improved real repair visits.

## Live and Offline

Use the existing `supabase/functions/ai-diagnose` integration and `SETUP.md` (Optional AI request assistance). A real run needs an authorized test customer and server-side Gemini configuration. The last documented hosted check returned unavailable; it did not validate model output. Keep keys out of Flutter. On refusal, timeout or unavailable service, show that the manual form still works. For an offline presentation, label a recording of a real run as recorded, or an illustrative slide as an example, never as a live result. Demo mode remains manual-only. No app changes, database migration, production rollout or external participant study are required for this plan.

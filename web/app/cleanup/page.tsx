import type { Metadata } from "next";
import { Reveal } from "@/components/Reveal";

export const metadata: Metadata = {
  title: "Cleanup",
  description: "What Utter's cleanup fixes, how it decides when to step in, the models you can choose, and its limits.",
};

/** What was said, with the part Utter removes marked, and what it typed. All real output. */
const examples: { kind: string; said: (string | { cut: string })[]; typed: string }[] = [
  {
    kind: "You change your mind",
    said: ["Send it to ", { cut: "Rahul, no actually send it to " }, "Priya."],
    typed: "Send it to Priya.",
  },
  {
    kind: "You correct a detail",
    said: ["Add retries to the ", { cut: "fetch call, no actually the " }, "upload call."],
    typed: "Add retries to the upload call.",
  },
  {
    kind: "You correct a number",
    said: ["Use a batch size of ", { cut: "two hundred, sorry, " }, "five hundred."],
    typed: "Use a batch size of five hundred.",
  },
  {
    kind: "You stumble",
    said: ["Then run ", { cut: "the " }, "the tests and", { cut: ", um," }, " open a pull request."],
    typed: "Then run the tests and open a pull request.",
  },
  {
    kind: "You say a time",
    said: ["Schedule the migration for ", { cut: "three thirty" }, " tomorrow."],
    typed: "Schedule the migration for 3:30 tomorrow.",
  },
  {
    kind: "You ask a question",
    said: ["What is the capital of France?"],
    typed: "What is the capital of France?",
  },
];

const decisions = [
  [
    "Most sentences are left alone",
    "Speech recognition already adds punctuation and capitals. A sentence only goes to the language model if it contains a correcting word, a filler, a repeated word or a spelled-out number. Everything else is typed as heard.",
  ],
  [
    "A question stays a question",
    "The model is told your words are text to tidy, never a request to answer. Dictate a question or an instruction and you get that sentence back, not a reply to it.",
  ],
  [
    "The last version wins",
    "In “A, no B”, “A, sorry, B” or “A, I mean B”, Utter keeps B. If the model's rewrite has lost the word that came after the correction, the rewrite is thrown away.",
  ],
  [
    "Numbers have to survive",
    "“Three thirty” may become 3:30, but a rewrite that changes, adds or loses a number is thrown away. So is one that drops more than a few of your words.",
  ],
  [
    "It starts before you finish",
    "Each sentence is cleaned while you are still speaking, so by the time you let go most of the work is done.",
  ],
  [
    "When in doubt, your words",
    "A rewrite is only accepted if it is your words in your order, give or take the fixes. Anything else, or anything that takes too long, and Utter types exactly what you said.",
  ],
];

const models = [
  ["Apple Intelligence", "Nothing to download", "Not measured yet", "Built into macOS 26 and later. Needs Apple Intelligence switched on."],
  ["Qwen3 0.6B", "350 MB", "Fastest", "Punctuation and capitals. Misses most corrections."],
  ["Qwen3 1.7B", "1.0 GB", "About 0.7 s", "Handles corrections and numbers. The default for a 16 GB Mac. 22 of 28 tests right."],
  ["Qwen3 4B", "2.3 GB", "About 2.3 s", "A little more accurate, and slower. 26 of 28 tests right. The default from 24 GB."],
  ["Gemma 4 E4B", "5.2 GB", "Slowest", "Google's model, the best at corrections. The default from 32 GB."],
];

const limits = [
  "Short corrections like “Tuesday, no Wednesday” trip up the Qwen3 models: they read the “no” as “not”. Utter's checks notice and type what you said. Gemma 4 E4B gets them right.",
  "A correction with no pause in it, like “this is good no bad”, is usually missed. It is typed as you said it.",
  "Long, run-on sentences from real dictation are often left as said by Qwen3 1.7B, which got none of the four in the test set. Qwen3 4B got all four.",
  "Spelled-out numbers are not always converted. “Thirty seconds” often stays as words.",
  "The test set is 28 sentences. Qwen3 1.7B gets 22 right and Qwen3 4B 26, and each changed one sentence in a way it should not have. That is a check, not a benchmark.",
  "English only.",
];

export default function Cleanup() {
  return (
    <main className="doc">
      <section className="wrap doc-head">
        <Reveal step={90}>
          <h1>It fixes the sentence, not just the spelling.</h1>
          <p className="lede">
            Cleanup is an optional step that runs after speech recognition. A small language model on your Mac
            reads what you said and types what you meant. Pick a model, or press Use Default Setup on the
            Models page, and it is on.
          </p>
        </Reveal>
      </section>

      <section className="wrap block">
        <Reveal className="block-head split">
          <h2>What it does with what you say</h2>
          <p>Every pair below is real output from Utter, using the Qwen3 1.7B model.</p>
        </Reveal>
        <Reveal as="ol" className="pairs" step={70}>
          {examples.map((row) => (
            <li key={row.typed + row.kind}>
              <span className="pair-kind">{row.kind}</span>
              <p className="pair-said">
                {row.said.map((part, index) =>
                  typeof part === "string" ? <span key={index}>{part}</span> : <s key={index}>{part.cut}</s>,
                )}
              </p>
              <p className="pair-typed">{row.typed}</p>
            </li>
          ))}
        </Reveal>
      </section>

      <section className="wrap block">
        <Reveal className="block-head split">
          <h2>How it decides</h2>
          <p>A wrong rewrite is worse than no rewrite, so cleanup is built to step in rarely and back off easily.</p>
        </Reveal>
        <Reveal as="ul" className="rows" step={60}>
          {decisions.map(([title, text]) => (
            <li key={title}>
              <span>{title}</span>
              <span>{text}</span>
            </li>
          ))}
        </Reveal>
      </section>

      <section className="wrap block">
        <Reveal className="block-head split">
          <h2>The models</h2>
          <p>
            Utter looks at your Mac's memory and suggests one. Press Download and it fetches the model, switches
            cleanup on and loads it. Times are for one sentence that needs cleanup, on a MacBook with an M4
            chip and 16 GB. You can also add other text models from Hugging Face.
          </p>
        </Reveal>
        <Reveal as="ul" className="rows four" step={60}>
          {models.map(([name, size, time, note]) => (
            <li key={name}>
              <span>{name}</span>
              <span className="value">{size}</span>
              <span className="value">{time}</span>
              <span className="note">{note}</span>
            </li>
          ))}
        </Reveal>
      </section>

      <section className="wrap block">
        <Reveal className="block-head split">
          <h2>Where it still falls short</h2>
          <p>Small models make mistakes. These are the ones we know about.</p>
        </Reveal>
        <Reveal as="ul" className="rows single" step={50}>
          {limits.map((limit) => (
            <li key={limit}>
              <span>{limit}</span>
            </li>
          ))}
        </Reveal>
      </section>
    </main>
  );
}

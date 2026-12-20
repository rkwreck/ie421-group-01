# CME schema and fixture provenance

The decoder targets CME MDP 3.0 SBE schema ID 1, version 13, description date 2023-04-11, Template 46. The vendored traceable subset is `schema/mdp3_templates_subset_v13.xml`; its SHA-256 is `68eff534cd87da8c7588159e83611d31f3d1c1113c966c13b17b7c186646c228`. It was extracted from the FastMM mirror pinned at commit `2fbe69c490a917818df9f13e33f552549a1ca569`; the upstream license is preserved as `schema/FASTMM_LICENSE.txt`.

The implemented framing is packet sequence number, sending time, then one or more SBE messages with message-size prefix and the standard 8-byte SBE header. Template 46 root block length is 11 bytes. `NoMDEntries` has a 32-byte entry block and nested `NoOrderIDEntries` has a 24-byte block. Price uses the schema's implied exponent -9. Schema null/implied fields are skipped according to their declared encoding; unknown templates are skipped by declared message size.

`scripts/generate_assets.py` parses the XML and independently builds valid mixed-template, burst, and truncated packets. Generated expected records are in `fixtures/generated/expected_records.json`.

Limitation: CME distributes the current production schema through authenticated customer channels. No authenticated production download was available, so this is a pinned, hashed open-source mirror rather than a claim that the file was freshly retrieved from CME. Replace the schema and regenerate fixtures before connecting to a production feed if the venue version differs.

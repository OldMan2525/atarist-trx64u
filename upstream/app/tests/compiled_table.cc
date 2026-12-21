// The application's real core table under another name, for tests that need the compiled-in descriptor next to a table of their own (test_descgen: the record's core is
// compared with the compiled-in descriptor of the same core, while the start must not find that one). The Atari ST's app is its own build (run.sh stapp): its table is its core only.
#include "cores.h"
extern const CoreDesc atarist_desc;                       // cores/atarist/app/lib/atarist.cc (not in the shared cores.h: T192 D24)
extern const CoreDesc *const compiled_in_table[];
const CoreDesc *const compiled_in_table[] = { &atarist_desc, 0 };

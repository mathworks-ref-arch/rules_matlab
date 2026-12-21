/* Copyright 2026 The MathWorks, Inc. */

/*
 * A HAND-WRITTEN entry point for the model_top hierarchy.
 *
 * This file is not generated and never will be. It is here to answer one question
 * about the `facts` attribute on `simulink_codegen`: when the rule declares the
 * extraction targets for you, can you still bring your own sources? Yes — the
 * targets it declares are ordinary labels, so `srcs` is still a list you own and a
 * hand-written file goes in it beside them. See `model_top_custom_app` in
 * BUILD.bazel, which compiles exactly this file against the four generated models.
 *
 * It is also the realistic case. `//codegen/modelref:model_top_app` next to it links
 * the example main Embedded Coder generates, `ert_main.c`, which is a demonstration
 * rather than a deliverable: it leaves attaching the step function to a timer to you.
 * A shipped application replaces it with something like this, and calls the same three
 * generated entry points from wherever its real timebase is.
 *
 * Everything it needs comes through `deps = [":model_top"]`:
 *
 *   - `model_top.h`, via that library's `includes` — the projection of the include
 *     directories code generation reported, in code generation's own order.
 *   - `model_a.h` and `model_b.h` behind it, which `model_top.h` includes, from the
 *     libraries one `deps` edge away; and `shared_util.h` behind those, two away. Nothing
 *     in this package lists any of them.
 *   - The generated symbols below: the three entry points, the root I/O structs, and
 *     `TopGain`, the exported parameter that lives in the model_params.sldd data
 *     dictionary rather than in any of this code.
 *
 * What it does NOT need is `-DMODEL=model_top`. It calls the functions by name, so the
 * `model_top` library keeps its defines in `local_defines`.
 */

#include <stdio.h>

#include "model_top.h"

#define STEPS 5

int main(void)
{
    int step;

    model_top_initialize();

    /* TopGain comes from the data dictionary, so this is the value model_params.sldd
     * holds reaching a hand-written translation unit through the generated header. */
    printf("model_top: TopGain = %g\n", TopGain);

    for (step = 0; step < STEPS; ++step) {
        model_top_U.In1 = (double)step;
        model_top_step();
        printf("  step %d: In1 = %g -> Out1 = %g\n",
               step, model_top_U.In1, model_top_Y.Out1);
    }

    model_top_terminate();
    return 0;
}

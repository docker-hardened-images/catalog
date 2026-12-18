/*
 * Force-included into PyYAML's C extension only, and only when yaml.h lacks
 * LIBYAML_FEATURE_NEST_DEPTH_CONTROL (build-azfilesauth.sh).
 *
 * The HSP libyaml builds backport the CVE-2026-44842 nesting limit with
 * yaml_set_max_nest_level() but without libyaml 0.2.6's
 * yaml_get_max_nest_level() and LIBYAML_FEATURE_NEST_DEPTH_CONTROL. Without
 * the macro, PyYAML 6.0.5 defines static stubs of both functions, and the
 * setter stub conflicts with the header's declaration. This supplies the
 * macro and the getter as libyaml 0.2.6 defines it (src/parser.c).
 */
#define LIBYAML_FEATURE_NEST_DEPTH_CONTROL
extern int MAX_NESTING_LEVEL;
static inline int yaml_get_max_nest_level(void) { return MAX_NESTING_LEVEL; }

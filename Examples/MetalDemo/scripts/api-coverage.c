// api-coverage.c
// Prints the OCCTSwift symbols one module's sources refer to, read from a compiler index store.
// Built and run by api-coverage.sh.
//
// usage: api-coverage <libIndexStore.dylib> <store-directory> <module-name>

#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The parts of <indexstore/indexstore.h> used here; the header does not ship with Xcode.
typedef struct {
    const char *data;
    size_t length;
} StringRef;

static void *(*store_create)(const char *, void **);
static bool (*units_apply)(void *, unsigned, void *, bool (*)(void *, StringRef));
static void *(*unit_create)(void *, const char *, void **);
static void (*unit_dispose)(void *);
static StringRef (*unit_module)(void *);
static bool (*dependencies_apply)(void *, void *, bool (*)(void *, void *));
static int (*dependency_kind)(void *);
static StringRef (*dependency_name)(void *);
static void *(*record_create)(void *, const char *, void **);
static void (*record_dispose)(void *);
static bool (*occurrences_apply)(void *, void *, bool (*)(void *, void *));
static void *(*occurrence_symbol)(void *);
static StringRef (*symbol_usr)(void *);

#define DEPENDENCY_RECORD 2

typedef struct {
    char **items;
    size_t count, capacity;
} List;

static void push(List *list, StringRef string) {
    if (list->count == list->capacity) {
        list->capacity = list->capacity ? list->capacity * 2 : 1024;
        list->items = realloc(list->items, list->capacity * sizeof(char *));
    }
    list->items[list->count++] = strndup(string.data, string.length);
}

static bool on_unit(void *context, StringRef name) {
    push(context, name);
    return true;
}

static bool on_dependency(void *context, void *dependency) {
    if (dependency_kind(dependency) == DEPENDENCY_RECORD) push(context, dependency_name(dependency));
    return true;
}

static bool on_occurrence(void *context, void *occurrence) {
    StringRef usr = symbol_usr(occurrence_symbol(occurrence));
    char *text = strndup(usr.data, usr.length);
    // A mangled name in module OCCTSwift, not in OCCTSwiftTools or OCCTSwiftViewport.
    if (strstr(text, "9OCCTSwift") && !strstr(text, "14OCCTSwiftTools")
        && !strstr(text, "17OCCTSwiftViewport")) {
        push(context, usr);
    }
    free(text);
    return true;
}

static int compare(const void *a, const void *b) {
    return strcmp(*(char *const *)a, *(char *const *)b);
}

static void sort(List *list) {
    if (list->count) qsort(list->items, list->count, sizeof(char *), compare);
}

static bool repeated(const List *list, size_t i) {
    return i > 0 && strcmp(list->items[i], list->items[i - 1]) == 0;
}

int main(int argc, char **argv) {
    if (argc != 4) {
        fprintf(stderr, "usage: api-coverage <libIndexStore.dylib> <store> <module>\n");
        return 2;
    }
    void *library = dlopen(argv[1], RTLD_NOW);
    if (!library) {
        fprintf(stderr, "cannot open %s\n", argv[1]);
        return 1;
    }
#define LOAD(variable, name)                                  \
    do {                                                      \
        *(void **)(&variable) = dlsym(library, name);         \
        if (!variable) {                                      \
            fprintf(stderr, "libIndexStore lacks %s\n", name); \
            return 1;                                         \
        }                                                     \
    } while (0)
    LOAD(store_create, "indexstore_store_create");
    LOAD(units_apply, "indexstore_store_units_apply_f");
    LOAD(unit_create, "indexstore_unit_reader_create");
    LOAD(unit_dispose, "indexstore_unit_reader_dispose");
    LOAD(unit_module, "indexstore_unit_reader_get_module_name");
    LOAD(dependencies_apply, "indexstore_unit_reader_dependencies_apply_f");
    LOAD(dependency_kind, "indexstore_unit_dependency_get_kind");
    LOAD(dependency_name, "indexstore_unit_dependency_get_name");
    LOAD(record_create, "indexstore_record_reader_create");
    LOAD(record_dispose, "indexstore_record_reader_dispose");
    LOAD(occurrences_apply, "indexstore_record_reader_occurrences_apply_f");
    LOAD(occurrence_symbol, "indexstore_occurrence_get_symbol");
    LOAD(symbol_usr, "indexstore_symbol_get_usr");

    void *error = NULL;
    void *store = store_create(argv[2], &error);
    if (!store) {
        fprintf(stderr, "no index store at %s\n", argv[2]);
        return 1;
    }
    List units = {0}, records = {0}, symbols = {0};
    units_apply(store, 0, &units, on_unit);
    for (size_t i = 0; i < units.count; i++) {
        void *unit = unit_create(store, units.items[i], &error);
        if (!unit) continue;
        StringRef module = unit_module(unit);
        if (module.length == strlen(argv[3]) && memcmp(module.data, argv[3], module.length) == 0) {
            dependencies_apply(unit, &records, on_dependency);
        }
        unit_dispose(unit);
    }
    sort(&records);
    for (size_t i = 0; i < records.count; i++) {
        if (repeated(&records, i)) continue;
        void *record = record_create(store, records.items[i], &error);
        if (!record) continue;
        occurrences_apply(record, &symbols, on_occurrence);
        record_dispose(record);
    }
    sort(&symbols);
    for (size_t i = 0; i < symbols.count; i++) {
        if (!repeated(&symbols, i)) puts(symbols.items[i]);
    }
    return symbols.count ? 0 : 1;
}

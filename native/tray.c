// Optional StatusNotifierItem. The manager and editor never link GTK.
#include <libayatana-appindicator/app-indicator.h>
#include <glib-unix.h>
#include <signal.h>

static char *cli, *editor, *config;
static GtkWidget *menu, *au, *mx, *camera, *lights, *manager, *login;
static GSubprocess *session;
static gboolean startup, quitting;
static GDataInputStream *events;

static GtkWidget *add(const char *label, GCallback action) {
    GtkWidget *item = gtk_menu_item_new_with_label(label);
    if (action) g_signal_connect(item, "activate", action, NULL);
    else gtk_widget_set_sensitive(item, FALSE);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    return item;
}

static void title(GtkWidget *item, const char *text) {
    gtk_menu_item_set_label(GTK_MENU_ITEM(item), text);
}

static void on_line(GObject *stream, GAsyncResult *result, gpointer data) {
    (void)data;
    char *line = g_data_input_stream_read_line_finish_utf8(G_DATA_INPUT_STREAM(stream), result, NULL, NULL);
    if (!line) return;
    if (stream == (GObject *)events) {
        if (g_str_has_prefix(line, "AU05: ")) title(au, line);
        if (g_str_has_prefix(line, "MX Master 4: ")) title(mx, line);
        if (g_str_has_prefix(line, "Camera: ")) title(camera, line);
        if (g_str_has_prefix(line, "Inputs: ")) {
            title(au, "AU05: inactive");
            title(mx, "MX Master 4: inactive");
        }
        g_data_input_stream_read_line_async(events, G_PRIORITY_DEFAULT, NULL, on_line, NULL);
    }
    g_free(line);
}

static void exited(GObject *child, GAsyncResult *result, gpointer data) {
    (void)data;
    g_subprocess_wait_finish(G_SUBPROCESS(child), result, NULL);
    g_clear_object(&events);
    g_clear_object(&session);
    if (quitting) { gtk_main_quit(); return; }
    title(manager, "Start Manager");
    title(au, "Manager stopped");
    title(mx, "Inputs: inactive");
    title(camera, "Camera: off");
}

static void toggle_manager(void) {
    if (session) { g_subprocess_send_signal(session, SIGTERM); return; }
    session = g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE, NULL, cli, "session", config, NULL);
    if (!session) { title(manager, "Manager unavailable"); return; }
    title(manager, "Stop Manager");
    events = g_data_input_stream_new(g_subprocess_get_stdout_pipe(session));
    g_data_input_stream_read_line_async(events, G_PRIORITY_DEFAULT, NULL, on_line, NULL);
    g_subprocess_wait_async(session, NULL, exited, NULL);
}

static gboolean quit(gpointer data) {
    (void)data;
    quitting = TRUE;
    if (session) g_subprocess_send_signal(session, SIGTERM);
    else gtk_main_quit();
    return G_SOURCE_REMOVE;
}

static void settings(GtkWidget *item) {
    GSubprocess *child = g_subprocess_new(G_SUBPROCESS_FLAGS_NONE, NULL, editor, config,
        g_object_get_data(G_OBJECT(item), "camera") ? "camera" : NULL, NULL);
    if (child) g_object_unref(child);
    else title(item, "Install the Knurl editor");
}

static void completed(GObject *child, GAsyncResult *result, gpointer data) {
    GtkWidget *item = data;
    char *text = NULL;
    gboolean ok = g_subprocess_communicate_utf8_finish(G_SUBPROCESS(child), result, &text, NULL, NULL)
        && g_subprocess_get_successful(G_SUBPROCESS(child));
    if (item == login) {
        if (ok) startup = g_str_has_prefix(text, "on:") || g_str_has_prefix(text, "Enabled");
        title(login, !ok ? "Check login settings" : startup ? "Disable Login Startup" : "Start at Login");
    } else title(lights, ok ? "Lights: toggled" : "Lights: check Settings");
    gtk_widget_set_sensitive(item, TRUE);
    g_free(text);
}

static void command(GtkWidget *item) {
    gboolean status = item == NULL;
    if (status) item = login;
    const char *args[] = {cli, "lights", "--config", config, "toggle", NULL};
    const char *entry[] = {cli, "login", status ? "status" : startup ? "off" : "desktop", NULL};
    GSubprocess *task = g_subprocess_newv(item == login ? entry : args,
        G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_MERGE, NULL);
    if (!task) { title(item, "Knurl unavailable"); return; }
    gtk_widget_set_sensitive(item, FALSE);
    g_subprocess_communicate_utf8_async(task, NULL, NULL, completed, item);
    g_object_unref(task);
}

int main(int argc, char **argv) {
    if (argc != 3 || strcmp(argv[1], "menu") || !gtk_init_check(NULL, NULL)) {
        g_printerr("Knurl tray needs a graphical session. Use knurl run for the manager alone.\n");
        return 1;
    }
    config = argv[2];
    char *exe = g_file_read_link("/proc/self/exe", NULL);
    if (!exe) return 1;
    char *dir = g_path_get_dirname(exe);
    cli = g_build_filename(dir, "knurl", NULL);
    editor = g_build_filename(dir, "knurl-gui", NULL);
    g_free(dir);
    g_free(exe);
    menu = gtk_menu_new();
    au = add("AU05: inactive", NULL);
    mx = add("MX Master 4: inactive", NULL);
    camera = add("Camera: off", NULL);
    lights = add("Lights: on demand", NULL);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
    add("Toggle Lights", G_CALLBACK(command));
    GtkWidget *sources = add("Camera Sources…", G_CALLBACK(settings));
    g_object_set_data(G_OBJECT(sources), "camera", GINT_TO_POINTER(1));
    add("Open Settings…", G_CALLBACK(settings));
    manager = add("Start Manager", G_CALLBACK(toggle_manager));
    login = add("Start at Login", G_CALLBACK(command));
    add("Quit Knurl", G_CALLBACK(quit));
    gtk_widget_show_all(menu);
    // An unpacked archive has no themed icon.
    const char *icon = gtk_icon_theme_has_icon(gtk_icon_theme_get_default(), "knurl") ? "knurl" : "preferences-system";
    AppIndicator *indicator = g_object_new(APP_INDICATOR_TYPE, "id", "knurl",
        "category", "Hardware", "icon-name", icon, NULL);
    app_indicator_set_title(indicator, "Knurl");
    app_indicator_set_menu(indicator, GTK_MENU(menu));
    app_indicator_set_status(indicator, APP_INDICATOR_STATUS_ACTIVE);
    g_unix_signal_add(SIGTERM, quit, NULL);
    g_unix_signal_add(SIGINT, quit, NULL);
    command(NULL);
    toggle_manager();
    gtk_main();
    g_object_unref(indicator);
    return 0;
}

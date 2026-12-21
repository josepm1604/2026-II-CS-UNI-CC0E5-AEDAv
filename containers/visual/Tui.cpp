#include "Tui.h"
#include "../aliases.h"
#include "visualization.h"
#include "../../types.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdlib>
#include <deque>
#include <exception>
#include <iostream>
#include <memory>
#include <numbers>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#include <utility>
#include <vector>

namespace {

struct Rect {
    Int x = 0, y = 0, w = 0, h = 0;
};

namespace color {
constexpr std::string_view none = "";
constexpr std::string_view frame = "38;5;103";
constexpr std::string_view frame_on = "1;38;5;48";
constexpr std::string_view title = "1;38;5;183";
constexpr std::string_view title_on = "1;38;5;86";
constexpr std::string_view text = "38;5;253";
constexpr std::string_view dim = "38;5;245";
constexpr std::string_view sel = "1;38;5;231;48;5;62";
constexpr std::string_view key = "1;38;5;75";
constexpr std::string_view value = "1;38;5;87";
constexpr std::string_view accent = "1;38;5;220";
constexpr std::string_view ok = "1;38;5;83";
constexpr std::string_view err = "1;38;5;203";
constexpr std::string_view num = "38;5;156";
constexpr std::string_view str = "38;5;215";
constexpr std::string_view cursor = "7";
constexpr std::string_view palette[] = {"1;38;5;203", "1;38;5;215", "1;38;5;227", "1;38;5;120",
                                        "1;38;5;87",  "1;38;5;111", "1;38;5;177", "1;38;5;212"};
constexpr std::string_view hue(std::size_t i) { return palette[i % std::size(palette)]; }
} // namespace color

constexpr std::string_view k_round[] = {"╭", "╮", "╰", "╯", "─", "│"};
constexpr std::string_view k_heavy[] = {"┏", "┓", "┗", "┛", "━", "┃"};

/** Separa @p s en caracteres UTF-8; cada uno ocupa una columna en pantalla. */
std::vector<std::string_view> glyphs(std::string_view s) {
    std::vector<std::string_view> out;
    for (std::size_t i = 0; i < s.size();) {
        auto c = static_cast<Byte>(s[i]);
        std::size_t n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        n = std::min(n, s.size() - i);
        out.push_back(s.substr(i, n));
        i += n;
    }
    return out;
}

Int width_of(std::string_view s) { return static_cast<Int>(glyphs(s).size()); }

/** Pantalla de celdas (un carácter por celda) que se compone completa y se imprime de una vez. */
class Screen {
public:
    Screen(Int w, Int h) : m_w(w), m_h(h), m_cells(static_cast<std::size_t>(w * h)) {}

    Int w() const { return m_w; }
    Int h() const { return m_h; }

    void put(Int x, Int y, std::string_view g, std::string_view style) {
        if (x < 0 || y < 0 || x >= m_w || y >= m_h) return;
        auto& c = m_cells[static_cast<std::size_t>(y * m_w + x)];
        c.g.assign(g);
        c.style = style;
    }

    /** Escribe @p s en a lo más @p max_w columnas, cortando con "…"; devuelve las columnas usadas. */
    Int text(Int x, Int y, std::string_view s, std::string_view style, Int max_w) {
        if (max_w <= 0) return 0;
        auto gs = glyphs(s);
        Bool cut = static_cast<Int>(gs.size()) > max_w;
        Int n = cut ? max_w : static_cast<Int>(gs.size());
        for (Int i = 0; i < n; ++i)
            put(x + i, y, cut && i == n - 1 ? "…" : gs[static_cast<std::size_t>(i)], style);
        return n;
    }

    void fill(Rect r, std::string_view style = color::none) {
        for (Int y = r.y; y < r.y + r.h; ++y)
            for (Int x = r.x; x < r.x + r.w; ++x)
                put(x, y, " ", style);
    }

    void hline(Int x, Int y, Int w, std::string_view g, std::string_view style) {
        for (Int i = 0; i < w; ++i)
            put(x + i, y, g, style);
    }

    /** Marco con título; el panel con foco usa borde grueso para distinguirse también sin color. */
    void panel(Rect r, std::string_view title, Bool focused, std::string_view hue = color::none) {
        if (r.w < 2 || r.h < 2) return;
        const auto& b = focused ? k_heavy : k_round;
        auto st = hue.empty() ? (focused ? color::frame_on : color::frame) : hue;
        hline(r.x + 1, r.y, r.w - 2, b[4], st);
        hline(r.x + 1, r.y + r.h - 1, r.w - 2, b[4], st);
        for (Int y = r.y + 1; y < r.y + r.h - 1; ++y) {
            put(r.x, y, b[5], st);
            put(r.x + r.w - 1, y, b[5], st);
        }
        put(r.x, r.y, b[0], st);
        put(r.x + r.w - 1, r.y, b[1], st);
        put(r.x, r.y + r.h - 1, b[2], st);
        put(r.x + r.w - 1, r.y + r.h - 1, b[3], st);
        if (!title.empty())
            text(r.x + 2, r.y, " " + std::string(title) + " ", hue.empty() ? (focused ? color::title_on : color::title) : hue, r.w - 4);
    }

    /** Texto alineado a la derecha sobre el borde inferior de @p r. */
    void footer(Rect r, std::string_view s, std::string_view style) {
        Int w = std::min(width_of(s), r.w - 4);
        text(r.x + r.w - 2 - w, r.y + r.h - 1, s, style, w);
    }

    void flush(std::ostream& os) const {
        static const Bool no_color = std::getenv("NO_COLOR") != nullptr;
        std::string out = "\033[H";
        std::string_view cur = "\x01";
        for (Int y = 0; y < m_h; ++y) {
            for (Int x = 0; x < m_w; ++x) {
                const auto& c = m_cells[static_cast<std::size_t>(y * m_w + x)];
                auto st = c.style;
                if (no_color) st = (st == color::sel || st == color::cursor) ? std::string_view("7") : color::none;
                if (st != cur) {
                    out += "\033[0m";
                    if (!st.empty()) out.append("\033[").append(st).append("m");
                    cur = st;
                }
                out += c.g;
            }
            if (y + 1 < m_h) out += "\r\n";
        }
        out += "\033[0m";
        os << out << std::flush;
    }

private:
    struct Cell {
        std::string g = " ";
        std::string_view style;
    };
    Int m_w, m_h;
    std::vector<Cell> m_cells;
};

/** Escribe @p s carácter a carácter, descartando lo que cae fuera de @p clip. */
void put_clipped(Screen& s, Rect clip, Int x, Int y, std::string_view text, std::string_view style) {
    if (y < clip.y || y >= clip.y + clip.h) return;
    for (auto g : glyphs(text)) {
        if (x >= clip.x && x < clip.x + clip.w) s.put(x, y, g, style);
        ++x;
    }
}

void on_winch(Int) {}

/** Terminal en modo raw y pantalla alternativa; restaura todo al salir. */
class TerminalGuard {
public:
    TerminalGuard() {
        tcgetattr(STDIN_FILENO, &m_orig);
        termios raw = m_orig;
        raw.c_lflag &= ~static_cast<tcflag_t>(ICANON | ECHO | ISIG);
        raw.c_cc[VMIN] = 0;
        raw.c_cc[VTIME] = 2;
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);
        struct sigaction sa {};
        sa.sa_handler = on_winch; // sin SA_RESTART: read() se interrumpe y se redibuja con el nuevo tamaño
        sigemptyset(&sa.sa_mask);
        sigaction(SIGWINCH, &sa, nullptr);
        std::cout << "\033[?1049h\033[?25l" << std::flush;
    }
    ~TerminalGuard() {
        std::cout << "\033[0m\033[?25h\033[?1049l" << std::flush;
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &m_orig);
    }
    TerminalGuard(const TerminalGuard&) = delete;
    TerminalGuard& operator=(const TerminalGuard&) = delete;

private:
    termios m_orig{};
};

struct KeyEvent {
    enum class Kind { None, Char, Up, Down, Left, Right, Enter, Tab, Backspace, Esc };
    Kind kind = Kind::None;
    Char ch = 0;
};

using K = KeyEvent::Kind;

Bool is_key(const KeyEvent& ev, K kind, Char ch) { return ev.kind == kind || (ev.kind == K::Char && ev.ch == ch); }

KeyEvent read_key() {
    Byte c = 0;
    if (read(STDIN_FILENO, &c, 1) <= 0) return {};
    if (c == '\r' || c == '\n') return {K::Enter, 0};
    if (c == '\t') return {K::Tab, 0};
    if (c == 127 || c == '\b') return {K::Backspace, 0};
    if (c == 27) {
        termios cur{};
        tcgetattr(STDIN_FILENO, &cur);
        termios nonblock = cur;
        nonblock.c_cc[VMIN] = 0;
        nonblock.c_cc[VTIME] = 1;
        tcsetattr(STDIN_FILENO, TCSANOW, &nonblock);
        Byte seq[2]{};
        ssize_t n1 = read(STDIN_FILENO, &seq[0], 1);
        ssize_t n2 = n1 > 0 ? read(STDIN_FILENO, &seq[1], 1) : 0;
        tcsetattr(STDIN_FILENO, TCSANOW, &cur);
        if (n2 > 0 && (seq[0] == '[' || seq[0] == 'O')) {
            if (seq[1] == 'A') return {K::Up, 0};
            if (seq[1] == 'B') return {K::Down, 0};
            if (seq[1] == 'C') return {K::Right, 0};
            if (seq[1] == 'D') return {K::Left, 0};
        }
        return {K::Esc, 0};
    }
    return {K::Char, static_cast<Char>(c)};
}

std::pair<Int, Int> terminal_size() {
    winsize ws{};
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0 && ws.ws_row > 0) return {ws.ws_col, ws.ws_row};
    return {100, 30};
}

template <typename T> std::string to_str(const T& val) {
    std::ostringstream os;
    os << val;
    return os.str();
}

std::optional<Int> parse_int(const std::string& s) {
    try {
        std::size_t pos = 0;
        Int v = std::stoi(s, &pos);
        while (pos < s.size() && s[pos] == ' ')
            ++pos;
        if (pos == s.size()) return v;
    } catch (const std::exception&) {
    }
    return std::nullopt;
}

std::optional<Real> parse_real(const std::string& s) {
    try {
        std::size_t pos = 0;
        Real v = std::stod(s, &pos);
        while (pos < s.size() && s[pos] == ' ')
            ++pos;
        if (pos == s.size()) return v;
    } catch (const std::exception&) {
    }
    return std::nullopt;
}

std::vector<std::string> split_tokens(const std::string& s) {
    std::istringstream is(s);
    std::vector<std::string> out;
    for (std::string tok; is >> tok;)
        out.push_back(std::move(tok));
    return out;
}

std::string col_name(Int col) {
    std::string s;
    for (; col > 0; col = (col - 1) / 26)
        s.insert(s.begin(), static_cast<Char>('A' + (col - 1) % 26));
    return s;
}

std::string cell_name(Int row, Int col) { return col_name(col) + std::to_string(row); }

void empty_hint(Screen& s, Rect a) { s.text(a.x, a.y, "(vacío)  pulsa [a] para agregar elementos", color::dim, a.w); }

/** Copia el dibujo de árbol de `visualization.h` dentro de @p a, desplazado por (@p sx, @p sy). */
template <visual::TreeView V> void draw_tree(Screen& s, Rect a, const V& view, Int sx, Int sy) {
    if (!view.valid(view.root())) return empty_hint(s, a);
    auto canvas = visual::detail::draw(view);
    const auto& rows = canvas.rows();
    for (Int r = 0; r < a.h && sy + r < static_cast<Int>(rows.size()); ++r) {
        const auto& row = rows[static_cast<std::size_t>(sy + r)];
        for (std::size_t x = 0; x < row.size(); ++x)
            if (!row[x].text.empty() && !row[x].blank())
                put_clipped(s, a, a.x + static_cast<Int>(x) - sx, a.y + r, row[x].text, row[x].style);
    }
}

template <class C> std::vector<std::string> values_of(const C& c) {
    std::vector<std::string> items;
    for (auto it = c.begin(); it != c.end(); ++it)
        items.push_back(to_str((*it).getValue()));
    return items;
}

/** Dibuja un arreglo como celdas contiguas con su índice debajo. */
template <class C> void draw_array(Screen& s, Rect a, const C& c, Int sy) {
    auto items = values_of(c);
    if (items.empty()) return empty_hint(s, a);
    Int cw = 3;
    for (const auto& v : items)
        cw = std::max(cw, width_of(v) + 2);
    auto per_row = static_cast<std::size_t>(std::max(1, (a.w - 1) / (cw + 1)));
    Int y = a.y - sy;
    for (std::size_t start = 0; start < items.size(); start += per_row, y += 5) {
        std::size_t n = std::min(items.size() - start, per_row);
        std::string top = "┌", bot = "└";
        for (std::size_t i = 0; i < n; ++i) {
            for (Int k = 0; k < cw; ++k) {
                top += "─";
                bot += "─";
            }
            top += i + 1 < n ? "┬" : "┐";
            bot += i + 1 < n ? "┴" : "┘";
        }
        put_clipped(s, a, a.x, y, top, color::frame);
        put_clipped(s, a, a.x, y + 2, bot, color::frame);
        for (std::size_t i = 0; i < n; ++i) {
            Int x = a.x + static_cast<Int>(i) * (cw + 1);
            const auto& v = items[start + i];
            std::string idx = std::to_string(start + i);
            put_clipped(s, a, x, y + 1, "│", color::frame);
            put_clipped(s, a, x + 1 + (cw - width_of(v)) / 2, y + 1, v, color::hue(start + i));
            put_clipped(s, a, x + 1 + (cw - width_of(idx)) / 2, y + 3, idx, color::dim);
        }
        put_clipped(s, a, a.x + static_cast<Int>(n) * (cw + 1), y + 1, "│", color::frame);
    }
}

/** Dibuja una lista enlazada como nodos en caja unidos por flechas, según su tipo de enlace. */
template <class C> void draw_chain(Screen& s, Rect a, const C& c, Int sy) {
    auto items = values_of(c);
    if (items.empty()) return empty_hint(s, a);
    constexpr std::string_view link = visual::DoubleLinkedView<C> ? " ⇄ " : " → ";
    constexpr std::string_view tail = visual::CircularView<C> ? " ↺ vuelve al inicio" : " → ∅";
    constexpr std::string_view head = "cabeza →  ";
    Int x = a.x, y = a.y - sy;
    Int head_w = width_of(head);
    put_clipped(s, a, x, y + 1, head, color::dim);
    if (x + head_w > a.x + a.w) {
        x = a.x + 2;
        y += 4;
    } else {
        x += head_w;
    }
    for (std::size_t i = 0; i < items.size(); ++i) {
        Int vw = width_of(items[i]);
        Int bw = vw + 4;
        std::string_view conn = i + 1 < items.size() ? link : tail;
        std::string_view conn_st = i + 1 < items.size() ? color::frame_on : color::accent;
        Int cw = width_of(conn);
        if (x + bw > a.x + a.w && x > a.x) {
            x = a.x + 2;
            y += 4;
        }
        std::string rule;
        for (Int k = 0; k < vw + 2; ++k)
            rule += "─";
        auto box = color::hue(i);
        put_clipped(s, a, x, y, "┌" + rule + "┐", box);
        put_clipped(s, a, x, y + 1, "│", box);
        put_clipped(s, a, x + 2, y + 1, items[i], box);
        put_clipped(s, a, x + bw - 1, y + 1, "│", box);
        put_clipped(s, a, x, y + 2, "└" + rule + "┘", box);
        x += bw;
        if (x + cw > a.x + a.w && x > a.x) {
            x = a.x + 2;
            y += 4;
        }
        put_clipped(s, a, x, y + 1, conn, conn_st);
        x += cw;
    }
}

struct Msg {
    std::string text;
    Bool ok = true;
};

struct Action {
    Char key;
    std::string label;
    std::string prompt; // vacío: se ejecuta sin pedir texto
};

const Msg bad_int{"ingresa un número entero (ej. 42)", false};

/** Interfaz común de cada container mostrado en la TUI. */
class ContainerTab {
public:
    ContainerTab(std::string name, std::string about, std::string legend = "")
        : m_name(std::move(name)), m_about(std::move(about)), m_legend(std::move(legend)) {}
    virtual ~ContainerTab() = default;

    const std::string& name() const { return m_name; }
    const std::string& about() const { return m_about; }
    const std::string& legend() const { return m_legend; }

    virtual std::string summary() const = 0;
    virtual std::vector<Action> actions() const = 0;
    virtual Msg run(Char key, const std::string& input) = 0;
    virtual void render(Screen& s, Rect area) const = 0;

    virtual Bool navigate(const KeyEvent&) { return false; }
    virtual Char enter_action() const { return 0; }
    virtual std::string initial_input(Char) const { return ""; }

    void scroll(Int dx, Int dy) {
        m_sx = std::max(0, m_sx + dx);
        m_sy = std::max(0, m_sy + dy);
    }

protected:
    Int m_sx = 0;
    Int m_sy = 0;
    Ref m_next_ref = 1;

private:
    std::string m_name, m_about, m_legend;
};

class VectorTab final : public ContainerTab {
public:
    VectorTab() : ContainerTab("Vector", "Arreglo dinámico: acceso por índice O(1), push_back amortizado O(1).") {
        for (Int v : {10, 20, 30, 40})
            m_vec.push_back(v, m_next_ref++);
    }
    std::string summary() const override { return std::to_string(m_vec.size()) + " elem"; }
    std::vector<Action> actions() const override {
        return {{'a', "Agregar al final", "Valor a agregar al final (entero)"},
                {'p', "Quitar el último", ""},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'a') {
            auto v = parse_int(in);
            if (!v) return bad_int;
            m_vec.push_back(*v, m_next_ref++);
            return {"push_back(" + std::to_string(*v) + ")"};
        }
        if (k == 'p') {
            if (m_vec.size() == 0) return {"el vector ya está vacío", false};
            m_vec.pop_back();
            return {"pop_back()"};
        }
        if (k == 'c') {
            m_vec.clear();
            return {"clear()"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override { draw_array(s, a, m_vec, m_sy); }

private:
    VectorOf<Int> m_vec;
};

template <typename ListType> class LinkedListTab final : public ContainerTab {
public:
    LinkedListTab(std::string name, std::string about) : ContainerTab(std::move(name), std::move(about)) {
        for (Int v : {15, 5, 30, 20})
            m_list.insert(v, m_next_ref++);
    }
    std::string summary() const override { return std::to_string(values_of(m_list).size()) + " nodos"; }
    std::vector<Action> actions() const override {
        return {{'a', "Insertar (queda ordenado)", "Valor a insertar (entero)"}, {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'a') {
            auto v = parse_int(in);
            if (!v) return bad_int;
            m_list.insert(*v, m_next_ref++);
            return {"insert(" + std::to_string(*v) + ")"};
        }
        if (k == 'c') {
            m_list.clear();
            return {"clear()"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override { draw_chain(s, a, m_list, m_sy); }

private:
    ListType m_list;
};

template <typename HeapType> class HeapTab final : public ContainerTab {
public:
    HeapTab(std::string name, std::string about)
        : ContainerTab(std::move(name), std::move(about), "Cada nodo se muestra como (valor, ref).") {
        for (Int v : {40, 15, 30, 8, 25, 50})
            m_heap.push(v, m_next_ref++);
    }
    std::string summary() const override {
        if (m_heap.empty()) return "vacío";
        return std::to_string(m_heap.size()) + " · raíz " + std::to_string(m_heap.top().getValue());
    }
    std::vector<Action> actions() const override {
        return {{'a', "Insertar", "Valor a insertar (entero)"}, {'p', "Extraer la raíz", ""}, {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'a') {
            auto v = parse_int(in);
            if (!v) return bad_int;
            m_heap.push(*v, m_next_ref++);
            return {"push(" + std::to_string(*v) + ")"};
        }
        if (k == 'p') {
            if (m_heap.empty()) return {"el heap está vacío", false};
            return {"pop() → " + std::to_string(m_heap.pop().getValue())};
        }
        if (k == 'c') {
            m_heap.clear();
            return {"clear()"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override { draw_tree(s, a, m_heap.tree_view(), m_sx, m_sy); }

private:
    HeapType m_heap;
};

template <typename TreeType> class SearchTreeTab final : public ContainerTab {
public:
    SearchTreeTab(std::string name, std::string about)
        : ContainerTab(std::move(name), std::move(about), "Cada nodo se muestra como (valor, ref).") {
        for (Int v : {50, 30, 70, 20, 40, 60, 80})
            m_tree.insert(v, m_next_ref++);
    }
    std::string summary() const override { return std::to_string(m_tree.size()) + " nodos"; }
    std::vector<Action> actions() const override {
        return {{'a', "Insertar", "Valor a insertar (entero)"},
                {'d', "Eliminar", "Valor a eliminar (entero)"},
                {'f', "Buscar", "Valor a buscar (entero)"},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'c') {
            m_tree.clear();
            return {"clear()"};
        }
        auto v = parse_int(in);
        if (!v) return bad_int;
        auto n = std::to_string(*v);
        if (k == 'a') {
            m_tree.insert(*v, m_next_ref++);
            return {"insert(" + n + ")"};
        }
        if (k == 'd') return m_tree.remove(*v) ? Msg{"remove(" + n + ")"} : Msg{n + " no está en el árbol", false};
        if (k == 'f') return m_tree.contains(*v) ? Msg{n + " encontrado"} : Msg{n + " no encontrado", false};
        return {};
    }
    void render(Screen& s, Rect a) const override { draw_tree(s, a, m_tree.tree_view(), m_sx, m_sy); }

private:
    TreeType m_tree;
};

class BPlusTreeTab final : public ContainerTab {
public:
    BPlusTreeTab()
        : ContainerTab("BPlusTree", "Árbol B+: claves en hojas enlazadas en orden; los nodos internos solo guían la búsqueda.",
                       "Nodos: claves separadas por '|'. Las hojas enlazan en orden para consultas de rango.") {
        for (Int v : {10, 20, 30, 40, 50, 60, 70, 80, 90})
            m_tree.insert(v, m_next_ref++);
    }
    std::string summary() const override { return std::to_string(m_tree.size()) + " claves"; }
    std::vector<Action> actions() const override {
        return {{'a', "Insertar", "Valor a insertar (entero)"},
                {'d', "Eliminar", "Valor a eliminar (entero)"},
                {'f', "Buscar", "Valor a buscar (entero)"},
                {'r', "Buscar rango", "Rango min max (ej. 20 60)"},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'c') {
            m_tree.clear();
            return {"clear()"};
        }
        if (k == 'r') {
            auto toks = split_tokens(in);
            if (toks.size() != 2) return {"formato esperado: min max (ej. 20 60)", false};
            auto lo = parse_int(toks[0]), hi = parse_int(toks[1]);
            if (!lo || !hi) return bad_int;
            std::string found;
            Count n = m_tree.range(*lo, *hi, [&](const auto& node) {
                if (!found.empty()) found += ", ";
                found += std::to_string(node.getValue());
            });
            std::string hdr = "rango [" + std::to_string(*lo) + ", " + std::to_string(*hi) + "]: ";
            return n ? Msg{hdr + found + " (" + std::to_string(n) + ")"} : Msg{hdr + "sin resultados", false};
        }
        auto v = parse_int(in);
        if (!v) return bad_int;
        auto n = std::to_string(*v);
        if (k == 'a') return m_tree.insert(*v, m_next_ref++) ? Msg{"insert(" + n + ")"} : Msg{n + " ya está en el árbol", false};
        if (k == 'd') return m_tree.remove(*v) ? Msg{"remove(" + n + ")"} : Msg{n + " no está en el árbol", false};
        if (k == 'f') return m_tree.contains(*v) ? Msg{n + " encontrado"} : Msg{n + " no encontrado", false};
        return {};
    }
    void render(Screen& s, Rect a) const override {
        if (m_tree.empty()) return empty_hint(s, a);
        Int x = a.x + s.text(a.x, a.y, "Hojas (" + std::to_string(m_tree.leaf_count()) + "): ", color::dim, a.w);
        Bool first = true;
        for (auto it = m_tree.begin(); it != m_tree.end() && x < a.x + a.w; ++it) {
            if (!first) x += s.text(x, a.y, " → ", color::frame, a.x + a.w - x);
            x += s.text(x, a.y, std::to_string((*it).getValue()), color::value, a.x + a.w - x);
            first = false;
        }
        draw_tree(s, {a.x, a.y + 2, a.w, a.h - 2}, m_tree.tree_view(), m_sx, m_sy);
    }

private:
    BPlusTreeOf<Int> m_tree;
};

class RTreeTab final : public ContainerTab {
public:
    using RBox = ::Rect<Real>;

    RTreeTab()
        : ContainerTab("RTree", "Árbol R: índice espacial de rectángulos (MBR); busca por ventana y vecino más cercano.",
                       "Nodos: [minx miny maxx maxy] y, en hojas, los ids. A la derecha, el mapa de los rectángulos.") {
        const RBox shapes[] = {{0, 0, 2, 2}, {1, 1, 3, 3}, {5, 5, 7, 7}, {7, 1, 9, 3}, {2, 6, 4, 8}, {8, 7, 10, 9}};
        for (const auto& box : shapes) {
            Ref id = m_next_ref++;
            m_tree.insert(box, id);
            m_entries.emplace_back(id, box);
        }
    }
    std::string summary() const override { return std::to_string(m_tree.size()) + " rect"; }
    std::vector<Action> actions() const override {
        return {{'a', "Insertar rectángulo", "minx miny maxx maxy (ej. 2 2 5 4)"},
                {'d', "Eliminar por id", "Id del rectángulo a eliminar (ej. 1)"},
                {'s', "Buscar ventana", "Ventana minx miny maxx maxy (ej. 0 0 4 4)"},
                {'n', "Más cercano a (x,y)", "Punto x y (ej. 5 5)"},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'c') {
            m_tree.clear();
            m_entries.clear();
            return {"clear()"};
        }
        if (k == 'a' || k == 's') {
            auto toks = split_tokens(in);
            if (toks.size() != 4) return {"formato esperado: minx miny maxx maxy (ej. 0 0 4 4)", false};
            auto x1 = parse_real(toks[0]), y1 = parse_real(toks[1]), x2 = parse_real(toks[2]), y2 = parse_real(toks[3]);
            if (!x1 || !y1 || !x2 || !y2) return {"coordenadas numéricas inválidas", false};
            RBox box{*x1, *y1, *x2, *y2};
            if (!box.valid()) return {"rectángulo invertido (min debe ser <= max)", false};
            if (k == 'a') {
                Ref id = m_next_ref++;
                m_tree.insert(box, id);
                m_entries.emplace_back(id, box);
                return {"insert id=" + std::to_string(id) + " [" + to_str(box) + "]"};
            }
            m_window = box;
            m_window_until = std::chrono::steady_clock::now() + std::chrono::seconds(5);
            std::string found;
            Count n = m_tree.search(box, [&](const RBox&, Ref ref) {
                if (!found.empty()) found += ", ";
                found += std::to_string(ref);
            });
            std::string hdr = "ventana [" + to_str(box) + "]: ";
            return n ? Msg{hdr + "ids " + found + " (" + std::to_string(n) + ")"} : Msg{hdr + "sin coincidencias", false};
        }
        if (k == 'd') {
            auto id = parse_int(in);
            if (!id) return bad_int;
            auto it = std::find_if(m_entries.begin(), m_entries.end(),
                                   [&](const auto& e) { return e.first == static_cast<Ref>(*id); });
            if (it == m_entries.end()) return {"no existe id " + std::to_string(*id), false};
            m_tree.remove(it->second, it->first);
            m_entries.erase(it);
            return {"remove id=" + std::to_string(*id)};
        }
        if (k == 'n') {
            auto toks = split_tokens(in);
            if (toks.size() != 2) return {"formato esperado: x y (ej. 5 5)", false};
            auto x = parse_real(toks[0]), y = parse_real(toks[1]);
            if (!x || !y) return {"coordenadas numéricas inválidas", false};
            auto res = m_tree.nearest(*x, *y);
            if (!res) return {"el árbol está vacío", false};
            return {"más cercano a (" + to_str(*x) + ", " + to_str(*y) + "): id=" + std::to_string(res->getRef()) + " [" +
                    to_str(res->getValue()) + "]"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override {
        if (m_tree.empty()) return empty_hint(s, a);
        Int x = a.x + s.text(a.x, a.y, "MBR: ", color::dim, a.w);
        x += s.text(x, a.y, "[" + to_str(m_tree.bounds()) + "]", color::accent, a.x + a.w - x);
        x += s.text(x, a.y, "   altura: ", color::dim, a.x + a.w - x);
        s.text(x, a.y, std::to_string(m_tree.height()), color::value, a.x + a.w - x);

        x = a.x + s.text(a.x, a.y + 1, "Entradas: ", color::dim, a.w);
        for (const auto& [id, box] : m_entries) {
            if (x >= a.x + a.w) break;
            x += s.text(x, a.y + 1, std::to_string(id) + ":[" + to_str(box) + "]  ", color::value, a.x + a.w - x);
        }
        Rect body{a.x, a.y + 3, a.w, a.h - 3};
        constexpr Int min_map = 24;
        if (body.w < 2 * min_map) return draw_tree(s, body, m_tree.tree_view(), m_sx, m_sy);
        Int mw = std::max(min_map, body.w / 3);
        Rect map{body.x + body.w - mw, body.y, mw, body.h};
        for (Int y = body.y; y < body.y + body.h; ++y)
            s.put(map.x - 1, y, "│", color::dim);
        draw_tree(s, {body.x, body.y, body.w - mw - 1, body.h}, m_tree.tree_view(), m_sx, m_sy);
        draw_boxes(s, map);
    }

private:
    void draw_boxes(Screen& s, Rect m) const {
        if (m.w < 4 || m.h < 3) return;
        RBox b = m_tree.bounds();
        const Bool window = std::chrono::steady_clock::now() < m_window_until;
        if (window) b = b.united(m_window);
        Real dx = b.maxx - b.minx, dy = b.maxy - b.miny;
        Real k = std::min(dx > 0 ? (m.w - 1) / (2 * dx) : 1e9, dy > 0 ? (m.h - 1) / dy : 1e9);
        if (k >= 1e9) k = 1;
        auto col = [&](Real x) { return m.x + static_cast<Int>(std::lround((x - b.minx) * 2 * k)); };
        auto row = [&](Real y) { return m.y + static_cast<Int>(std::lround((b.maxy - y) * k)); };
        for (const auto& [id, box] : m_entries) {
            Int x0 = col(box.minx), x1 = col(box.maxx), y0 = row(box.maxy), y1 = row(box.miny);
            auto st = color::hue(static_cast<std::size_t>(id));
            if (x0 == x1 && y0 == y1) {
                put_clipped(s, m, x0, y0, "●", st);
            } else {
                for (Int x = x0; x <= x1; ++x) {
                    put_clipped(s, m, x, y0, "─", st);
                    put_clipped(s, m, x, y1, "─", st);
                }
                if (y0 != y1)
                    for (Int y = y0; y <= y1; ++y) {
                        put_clipped(s, m, x0, y, "│", st);
                        put_clipped(s, m, x1, y, "│", st);
                    }
                if (x0 != x1 && y0 != y1) {
                    put_clipped(s, m, x0, y0, "┌", st);
                    put_clipped(s, m, x1, y0, "┐", st);
                    put_clipped(s, m, x0, y1, "└", st);
                    put_clipped(s, m, x1, y1, "┘", st);
                }
            }
            std::string label = std::to_string(id);
            if (y1 - y0 >= 2 && x1 - x0 > width_of(label)) put_clipped(s, m, x0 + 1, y0 + 1, label, st);
            else put_clipped(s, m, x1 + 1, y0, label, st);
        }
        if (window) {
            Int x0 = col(m_window.minx), x1 = col(m_window.maxx), y0 = row(m_window.maxy), y1 = row(m_window.miny);
            for (Int x = x0; x <= x1; ++x) {
                put_clipped(s, m, x, y0, "═", color::accent);
                put_clipped(s, m, x, y1, "═", color::accent);
            }
            for (Int y = y0; y <= y1; ++y) {
                put_clipped(s, m, x0, y, "║", color::accent);
                put_clipped(s, m, x1, y, "║", color::accent);
            }
            put_clipped(s, m, x0, y0, "╔", color::accent);
            put_clipped(s, m, x1, y0, "╗", color::accent);
            put_clipped(s, m, x0, y1, "╚", color::accent);
            put_clipped(s, m, x1, y1, "╝", color::accent);
        }
    }

    RTreeOf<Real, 4> m_tree;
    std::vector<std::pair<Ref, RBox>> m_entries;
    RBox m_window{};
    std::chrono::steady_clock::time_point m_window_until{};
};

class GraphTab final : public ContainerTab {
public:
    GraphTab()
        : ContainerTab("Graph", "Grafo ponderado con posiciones 2D: recorridos BFS/DFS y camino mínimo (A* / Dijkstra).",
                       "Mapa: vértices en su (x,y), aristas con su peso, flecha si es dirigida. Debajo, la adyacencia.") {
        for (const auto& [k, x, y] : {std::tuple<const Char*, Real, Real>{"A", 0, 0}, {"B", 2, 0}, {"C", 1, 2},
                                      {"D", 4, 1}, {"E", 5, 3}, {"F", 6, 0}})
            add_v(k, x, y);
        for (const auto& [u, v, w] : {std::tuple<const Char*, const Char*, Real>{"A", "B", 2}, {"A", "C", 2.5},
                                      {"B", "D", 2.5}, {"C", "D", 3.2}, {"D", "E", 2.2}, {"B", "F", 4}})
            m_graph.add_edge(u, v, w);
    }
    std::string summary() const override {
        return std::to_string(m_graph.vertex_count()) + "V · " + std::to_string(m_graph.edge_count()) + "A";
    }
    std::vector<Action> actions() const override {
        return {{'v', "Agregar vértice", "nombre [x y] (ej. G 3 4)"},
                {'a', "Agregar arista", "origen destino [peso] [d] (ej. A D 3)"},
                {'d', "Quitar arista", "origen destino [d] (ej. A B)"},
                {'b', "BFS desde vértice", "Vértice inicial (ej. A)"},
                {'f', "DFS desde vértice", "Vértice inicial (ej. A)"},
                {'p', "Camino mínimo (A*)", "origen destino (ej. A E)"},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'c') {
            m_graph.clear();
            m_vertices.clear();
            m_highlight.clear();
            m_is_path = false;
            m_last_info.clear();
            return {"clear()"};
        }
        auto toks = split_tokens(in);
        if (k == 'v') {
            if (toks.empty() || toks.size() == 2 || toks.size() > 3)
                return {"formato esperado: nombre [x y] (ej. G 3 4)", false};
            Real x = 0, y = 0;
            if (toks.size() == 3) {
                auto px = parse_real(toks[1]), py = parse_real(toks[2]);
                if (!px || !py) return {"coordenadas numéricas inválidas", false};
                x = *px;
                y = *py;
            }
            add_v(toks[0], x, y);
            return {"add_vertex(" + toks[0] + ", " + to_str(x) + ", " + to_str(y) + ")"};
        }
        if (k == 'a') {
            if (toks.size() < 2 || toks.size() > 4) return {"formato esperado: origen destino [peso] [d]", false};
            Real w = 1;
            Bool directed = false;
            if (toks.size() >= 3) {
                if (toks[2] == "d" || toks[2] == "D") {
                    directed = true;
                } else {
                    auto pw = parse_real(toks[2]);
                    if (!pw) return {"peso numérico inválido", false};
                    w = *pw;
                }
            }
            if (toks.size() == 4) {
                if (toks[3] != "d" && toks[3] != "D") return {"usa 'd' al final para arista dirigida", false};
                directed = true;
            }
            m_graph.add_edge(toks[0], toks[1], w, directed);
            m_highlight.clear();
            m_is_path = false;
            m_last_info.clear();
            return {toks[0] + (directed ? " → " : " — ") + toks[1] + " (peso " + to_str(w) + ")"};
        }
        if (k == 'd') {
            if (toks.size() < 2 || toks.size() > 3) return {"formato esperado: origen destino [d]", false};
            Bool directed = toks.size() == 3 && (toks[2] == "d" || toks[2] == "D");
            if (toks.size() == 3 && !directed) return {"usa 'd' al final para quitar solo dirigida", false};
            Bool ok = m_graph.remove_edge(toks[0], toks[1], directed);
            m_highlight.clear();
            m_is_path = false;
            m_last_info.clear();
            return ok ? Msg{"arista eliminada"} : Msg{"no existía la arista", false};
        }
        if (k == 'b' || k == 'f') {
            if (toks.size() != 1) return {"ingresa un único vértice inicial (ej. A)", false};
            if (!m_graph.has_vertex(toks[0])) return {"no existe el vértice '" + toks[0] + "'", false};
            m_highlight.clear();
            m_is_path = false;
            auto visit = [&](const std::string& v) { m_highlight.push_back(v); };
            if (k == 'b') m_graph.bfs(toks[0], visit);
            else m_graph.dfs(toks[0], visit);
            std::string seq;
            for (std::size_t i = 0; i < m_highlight.size(); ++i)
                seq += (i ? " → " : "") + m_highlight[i];
            m_last_info = std::string(k == 'b' ? "BFS(" : "DFS(") + toks[0] + "): " + seq;
            return {m_last_info};
        }
        if (k == 'p') {
            if (toks.size() != 2) return {"formato esperado: origen destino (ej. A E)", false};
            if (!m_graph.has_vertex(toks[0]) || !m_graph.has_vertex(toks[1]))
                return {"vértice origen o destino no existe", false};
            auto path = m_graph.shortest_path(toks[0], toks[1]);
            m_highlight.clear();
            m_is_path = path.found;
            if (!path.found) {
                m_last_info = "Sin camino de " + toks[0] + " a " + toks[1];
                return {m_last_info, false};
            }
            std::string seq;
            for (Count i = 0; i < path.vertices.size(); ++i) {
                const auto& v = path.vertices[i].getValue();
                m_highlight.push_back(v);
                seq += (i ? " → " : "") + v;
            }
            m_last_info = "A* " + seq + "  [costo " + to_str(path.cost) + "]";
            return {m_last_info};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override {
        if (m_graph.empty()) return empty_hint(s, a);
        Int top = a.y;
        if (!m_last_info.empty()) {
            s.text(a.x, top, m_last_info, color::accent, a.w);
            top += 2;
        }
        Int left = a.y + a.h - top;
        Int table_h = static_cast<Int>(m_vertices.size()) + 3;
        Int map_h = std::clamp(left - table_h, std::min(left, 8), left);
        draw_map(s, {a.x, top, a.w, map_h});
        if (left - map_h > 1) draw_table(s, {a.x, top + map_h + 1, a.w, left - map_h - 1});
    }

private:
    Bool highlighted(const std::string& key) const {
        return std::find(m_highlight.begin(), m_highlight.end(), key) != m_highlight.end();
    }

    /** Indica si `a → b` es un tramo consecutivo del último camino de A*. */
    Bool on_path(const std::string& a, const std::string& b) const {
        if (!m_is_path) return false;
        for (std::size_t i = 0; i + 1 < m_highlight.size(); ++i)
            if ((m_highlight[i] == a && m_highlight[i + 1] == b) || (m_highlight[i] == b && m_highlight[i + 1] == a))
                return true;
        return false;
    }

    /** Dibuja el grafo en el plano: aristas en Braille (2×4 puntos por celda), pesos, flechas y vértices encima. */
    void draw_map(Screen& s, Rect m) const {
        if (m.w < 4 || m.h < 3) return;
        Int kw = 1;
        Real minx = m_vertices.front().x, maxx = minx, miny = m_vertices.front().y, maxy = miny;
        for (const auto& v : m_vertices) {
            kw = std::max(kw, width_of(v.key));
            minx = std::min(minx, v.x), maxx = std::max(maxx, v.x);
            miny = std::min(miny, v.y), maxy = std::max(maxy, v.y);
        }
        Real usable_w = 2.0 * std::max<Int>(1, m.w - kw - 2) - 1, usable_h = 4.0 * (m.h - 2) - 1;
        Real dx = maxx - minx, dy = maxy - miny;
        Real scale = std::min(dx > 0 ? usable_w / dx : 1e9, dy > 0 ? usable_h / dy : 1e9);
        if (scale >= 1e9) scale = 1;
        Real offx = 2 + (usable_w - dx * scale) / 2, offy = 4 + (usable_h - dy * scale) / 2;
        auto px = [&](Real x) { return static_cast<Int>(std::lround(offx + (x - minx) * scale)); };
        auto py = [&](Real y) { return static_cast<Int>(std::lround(offy + (maxy - y) * scale)); };

        const Int sw = m.w * 2, sh = m.h * 4;
        std::vector<Byte> dots(static_cast<std::size_t>(m.w * m.h), 0);
        std::vector<Bool> hot(dots.size(), false);
        static constexpr Byte bit[4][2] = {{0x01, 0x08}, {0x02, 0x10}, {0x04, 0x20}, {0x40, 0x80}};
        auto plot = [&](Int x, Int y, Bool path) {
            if (x < 0 || y < 0 || x >= sw || y >= sh) return;
            auto i = static_cast<std::size_t>((y / 4) * m.w + x / 2);
            dots[i] |= bit[y % 4][x % 2];
            hot[i] = hot[i] || path;
        };
        struct Label {
            Int x, y;
            std::string text;
            std::string_view style;
        };
        std::vector<Label> labels;
        for (const auto& v : m_vertices)
            m_graph.neighbors(v.key, [&](const std::string& nb, Real w) {
                const VInfo& to = *std::find_if(m_vertices.begin(), m_vertices.end(), [&](const VInfo& u) { return u.key == nb; });
                Bool directed = !m_graph.has_edge(nb, v.key);
                if (!directed && nb < v.key) return;
                Bool path = on_path(v.key, nb);
                Int x0 = px(v.x), y0 = py(v.y), x1 = px(to.x), y1 = py(to.y);
                Int ex = std::abs(x1 - x0), ey = -std::abs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1;
                for (Int x = x0, y = y0, err = ex + ey;;) {
                    plot(x, y, path);
                    if (x == x1 && y == y1) break;
                    Int e2 = 2 * err;
                    if (e2 >= ey) err += ey, x += sx;
                    if (e2 <= ex) err += ex, y += sy;
                }
                auto style = path ? color::accent : color::dim;
                labels.push_back({(x0 + x1) / 4, (y0 + y1) / 8, to_str(w), style});
                if (directed && (x0 != x1 || y0 != y1)) {
                    static constexpr std::string_view arrows[] = {"→", "↗", "↑", "↖", "←", "↙", "↓", "↘"};
                    Real ang = std::atan2(static_cast<Real>(y0 - y1), static_cast<Real>(x1 - x0));
                    auto octant = static_cast<std::size_t>(std::lround(ang / (std::numbers::pi / 4)) + 8) % 8;
                    labels.push_back({(x0 + 3 * x1) / 8, (y0 + 3 * y1) / 16, std::string(arrows[octant]),
                                      path ? color::accent : color::frame_on});
                }
            });

        for (Int cy = 0; cy < m.h; ++cy)
            for (Int cx = 0; cx < m.w; ++cx) {
                auto i = static_cast<std::size_t>(cy * m.w + cx);
                if (!dots[i]) continue;
                Int cp = 0x2800 + dots[i];
                const Char g[] = {static_cast<Char>(0xE2), static_cast<Char>(0x80 | (cp >> 6 & 0x3F)),
                                  static_cast<Char>(0x80 | (cp & 0x3F))};
                s.put(m.x + cx, m.y + cy, std::string_view(g, 3), hot[i] ? color::accent : color::frame);
            }
        for (const auto& l : labels)
            put_clipped(s, m, m.x + l.x - width_of(l.text) / 2, m.y + l.y, l.text, l.style);
        for (std::size_t i = 0; i < m_vertices.size(); ++i) {
            const auto& v = m_vertices[i];
            Int cx = m.x + px(v.x) / 2, cy = m.y + py(v.y) / 4;
            Bool hl = highlighted(v.key);
            put_clipped(s, m, cx, cy, "●", hl ? color::accent : color::hue(i));
            put_clipped(s, m, cx + 1, cy, v.key, hl ? color::sel : color::hue(i));
        }
    }

    /** Tabla de adyacencia: vértice, posición y vecinos con su peso. */
    void draw_table(Screen& s, Rect a) const {
        Int y = a.y - m_sy;
        Int kw = 7, pw = 5;
        for (const auto& v : m_vertices) {
            kw = std::max(kw, width_of(v.key));
            pw = std::max(pw, width_of("(" + to_str(v.x) + "," + to_str(v.y) + ")"));
        }
        Int col_pos = a.x + kw + 2;
        Int col_sep = col_pos + pw + 1;
        put_clipped(s, a, a.x, y, "Vértice", color::title_on);
        put_clipped(s, a, col_pos, y, "Pos", color::title_on);
        put_clipped(s, a, col_sep, y, "│ Vecinos (peso)", color::title_on);
        std::string rule;
        for (Int i = 0; i < col_sep - a.x; ++i)
            rule += "─";
        put_clipped(s, a, a.x, y + 1, rule + "┼──────────────────", color::frame);
        y += 2;
        for (const auto& v : m_vertices) {
            Bool hl = std::find(m_highlight.begin(), m_highlight.end(), v.key) != m_highlight.end();
            put_clipped(s, a, a.x, y, v.key, hl ? color::accent : color::str);
            put_clipped(s, a, col_pos, y, "(" + to_str(v.x) + "," + to_str(v.y) + ")", color::dim);
            put_clipped(s, a, col_sep, y, "│", color::frame);
            Int x = col_sep + 2 - m_sx;
            Int count = 0;
            m_graph.neighbors(v.key, [&](const std::string& nb, Real w) {
                if (count > 0) {
                    put_clipped(s, a, x, y, "  ", color::text);
                    x += 2;
                }
                Bool nb_hl = std::find(m_highlight.begin(), m_highlight.end(), nb) != m_highlight.end();
                std::string lbl = nb + "(" + to_str(w) + ")";
                put_clipped(s, a, x, y, lbl, (hl && nb_hl) ? color::accent : color::value);
                x += width_of(lbl);
                ++count;
            });
            if (count == 0) put_clipped(s, a, col_sep + 2 - m_sx, y, "(aislado)", color::dim);
            ++y;
        }
    }

private:
    struct VInfo {
        std::string key;
        Real x = 0, y = 0;
    };

    void add_v(const std::string& key, Real x, Real y) {
        m_graph.add_vertex(key, x, y);
        for (auto& v : m_vertices) {
            if (v.key == key) {
                v.x = x;
                v.y = y;
                return;
            }
        }
        m_vertices.push_back({key, x, y});
    }

    GraphOf<std::string> m_graph;
    std::vector<VInfo> m_vertices;
    std::vector<std::string> m_highlight;
    Bool m_is_path = false;
    std::string m_last_info;
};

class HashTableTab final : public ContainerTab {
public:
    HashTableTab()
        : ContainerTab("HashTable", "Mapa clave → valor ordenado por clave (AVL por dentro): buscar, insertar y borrar en O(log n).") {
        m_table["ana"] = 18;
        m_table["luis"] = 20;
        m_table["maria"] = 16;
        m_table["pedro"] = 14;
    }
    std::string summary() const override { return std::to_string(m_table.size()) + " claves"; }
    std::vector<Action> actions() const override {
        return {{'a', "Guardar clave=valor", "Escribe clave=valor (ej. juan=19)"},
                {'d', "Eliminar clave", "Clave a eliminar"},
                {'f', "Buscar clave", "Clave a buscar"},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'a') {
            auto eq = in.find('=');
            if (eq == std::string::npos || eq == 0) return {"formato esperado: clave=entero", false};
            auto v = parse_int(in.substr(eq + 1));
            if (!v) return bad_int;
            std::string key = in.substr(0, eq);
            m_table[key] = *v;
            return {"[" + key + "] = " + std::to_string(*v)};
        }
        if (k == 'd') return m_table.remove(in) ? Msg{"eliminada '" + in + "'"} : Msg{"no existe '" + in + "'", false};
        if (k == 'f') {
            auto it = m_table.find(in);
            if (it == m_table.end()) return {"no existe '" + in + "'", false};
            return {in + " → " + std::to_string(it->second)};
        }
        if (k == 'c') {
            m_table.clear();
            return {"clear()"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override {
        if (m_table.empty()) return empty_hint(s, a);
        Int kw = 5;
        for (const auto& [k, v] : m_table)
            kw = std::max(kw, width_of(k));
        Int y = a.y - m_sy;
        put_clipped(s, a, a.x, y, "Clave", color::title_on);
        put_clipped(s, a, a.x + kw + 1, y, "│ Valor", color::title_on);
        std::string rule;
        for (Int i = 0; i < kw + 1; ++i)
            rule += "─";
        put_clipped(s, a, a.x, y + 1, rule + "┼──────", color::frame);
        y += 2;
        for (const auto& [k, v] : m_table) {
            put_clipped(s, a, a.x, y, k, color::str);
            put_clipped(s, a, a.x + kw + 1, y, "│", color::frame);
            put_clipped(s, a, a.x + kw + 3, y, std::to_string(v), color::num);
            ++y;
        }
    }

private:
    HashTableOf<std::string, Int> m_table;
};

class MerkleTab final : public ContainerTab {
public:
    MerkleTab()
        : ContainerTab("MerkleTree", "Árbol de hashes: cada padre es el hash de sus hijos; cambiar una hoja cambia la raíz. Hash de demostración, no criptográfico.",
                       "Nodos: (hash, nº de hoja); -1 = nodo interno.") {
        for (const Char* b : {"tx1", "tx2", "tx3", "tx4"}) {
            m_merkle.push_back(b);
            m_blocks.emplace_back(b);
        }
    }
    std::string summary() const override { return std::to_string(m_merkle.size()) + " hojas"; }
    std::vector<Action> actions() const override {
        return {{'a', "Agregar bloque", "Texto del nuevo bloque"},
                {'u', "Modificar hoja", "Escribe índice=texto (ej. 0=nuevo)"},
                {'c', "Vaciar", ""}};
    }
    Msg run(Char k, const std::string& in) override {
        if (k == 'a') {
            if (in.empty()) return {"el bloque no puede estar vacío", false};
            m_merkle.push_back(in);
            m_blocks.push_back(in);
            return {"push_back(\"" + in + "\") → nueva raíz " + std::to_string(m_merkle.root_hash())};
        }
        if (k == 'u') {
            auto eq = in.find('=');
            if (eq == std::string::npos) return {"formato esperado: índice=texto", false};
            auto idx = parse_int(in.substr(0, eq));
            if (!idx || *idx < 0 || static_cast<std::size_t>(*idx) >= m_merkle.size())
                return {"índice fuera de rango", false};
            m_merkle.update(static_cast<std::size_t>(*idx), in.substr(eq + 1));
            m_blocks[static_cast<std::size_t>(*idx)] = in.substr(eq + 1);
            return {"update(" + std::to_string(*idx) + ") → nueva raíz " + std::to_string(m_merkle.root_hash())};
        }
        if (k == 'c') {
            m_merkle = MerkleOf<std::string>{};
            m_blocks.clear();
            return {"clear()"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override {
        if (m_blocks.empty()) return empty_hint(s, a);
        Int x = a.x + s.text(a.x, a.y, "Raíz: ", color::dim, a.w);
        s.text(x, a.y, std::to_string(m_merkle.root_hash()), color::accent, a.x + a.w - x);
        x = a.x + s.text(a.x, a.y + 1, "Bloques: ", color::dim, a.w);
        for (std::size_t i = 0; i < m_blocks.size() && x < a.x + a.w; ++i)
            x += s.text(x, a.y + 1, "[" + std::to_string(i) + "] " + m_blocks[i] + "  ", color::value, a.x + a.w - x);
        draw_tree(s, {a.x, a.y + 3, a.w, a.h - 3}, m_merkle.tree_view(), m_sx, m_sy);
    }

private:
    MerkleOf<std::string> m_merkle;
    std::vector<std::string> m_blocks;
};

class SpreadsheetTab final : public ContainerTab {
public:
    SpreadsheetTab()
        : ContainerTab("Spreadsheet", "Hoja de cálculo: números, texto o fórmulas (=A1+B1, =SUMA(A1:B2), =PROM(A1,B1)).") {
        for (auto [cell, src] : {std::pair{"A1", "10"}, {"A2", "20"}, {"B1", "5"}, {"B2", "=A1+A2*B1"},
                                 {"C1", "=SUMA(A1:B1)"}, {"C2", "=PROM(A1,A2,B1)"}})
            set(cell, src);
    }
    std::string summary() const override { return "celda " + cell_name(m_row, m_col); }
    std::vector<Action> actions() const override {
        return {{'e', "Editar celda (o Enter)", "Editar " + cell_name(m_row, m_col) + ": número, texto o =fórmula"},
                {'d', "Borrar celda", ""},
                {'t', m_show_ast ? "Ocultar árbol de fórmula" : "Mostrar árbol de fórmula", ""},
                {'c', "Vaciar hoja", ""}};
    }
    Char enter_action() const override { return 'e'; }
    std::string initial_input(Char) const override {
        auto it = m_src.find(cell_name(m_row, m_col));
        return it != m_src.end() ? it->second : "";
    }
    Bool navigate(const KeyEvent& ev) override {
        if (is_key(ev, K::Up, 'k')) m_row = std::max(1, m_row - 1);
        else if (is_key(ev, K::Down, 'j')) ++m_row;
        else if (is_key(ev, K::Left, 'h')) m_col = std::max(1, m_col - 1);
        else if (is_key(ev, K::Right, 'l')) ++m_col;
        else return false;
        return true;
    }
    Msg run(Char k, const std::string& in) override {
        std::string target = cell_name(m_row, m_col);
        if (k == 'e') {
            if (in.empty()) return run('d', in);
            try {
                set(target, in);
            } catch (const std::exception& e) {
                return {target + ": " + e.what(), false};
            }
            return {target + " = " + m_sheet.text(target)};
        }
        if (k == 'd') {
            m_src.remove(target);
            return m_sheet.remove(target) ? Msg{target + " borrada"} : Msg{target + " ya estaba vacía", false};
        }
        if (k == 't') {
            m_show_ast = !m_show_ast;
            return {m_show_ast ? "árbol de fórmula visible" : "árbol de fórmula oculto"};
        }
        if (k == 'c') {
            m_sheet = SheetOf<Real>{};
            m_src.clear();
            m_row = m_col = 1;
            return {"hoja vaciada"};
        }
        return {};
    }
    void render(Screen& s, Rect a) const override {
        std::string cur = cell_name(m_row, m_col);
        std::string val = m_sheet.text(cur);
        Int x = a.x + s.text(a.x, a.y, cur, color::accent, a.w);
        x += s.text(x, a.y, " = ", color::dim, a.x + a.w - x);
        x += s.text(x, a.y, val.empty() ? "(vacía)" : val, color::value, a.x + a.w - x);
        if (auto src = initial_input(0); !src.empty() && src[0] == '=') {
            x += s.text(x, a.y, "    fórmula: ", color::dim, a.x + a.w - x);
            s.text(x, a.y, src, color::accent, a.x + a.w - x);
        }

        Rect grid{a.x, a.y + 2, a.w, a.h - 2};
        Rect ast{};
        if (m_show_ast && a.h >= 14) {
            grid.h = (a.h - 2) / 2;
            ast = {a.x, grid.y + grid.h + 1, a.w, a.y + a.h - (grid.y + grid.h + 1)};
        }

        constexpr Int cw = 11, hw = 4;
        Int vis_cols = std::max(1, (grid.w - hw - 1) / (cw + 1));
        Int vis_rows = std::max(1, grid.h - 2);
        Int c0 = std::max(1, m_col - vis_cols + 1);
        Int r0 = std::max(1, m_row - vis_rows + 1);

        s.hline(grid.x, grid.y + 1, hw + vis_cols * (cw + 1), "─", color::frame);
        s.put(grid.x + hw, grid.y, "│", color::frame);
        s.put(grid.x + hw, grid.y + 1, "┼", color::frame);
        for (Int c = 0; c < vis_cols; ++c) {
            Int col = c0 + c, px = grid.x + hw + 1 + c * (cw + 1);
            std::string h = col_name(col);
            s.text(px + (cw - width_of(h)) / 2, grid.y, h, col == m_col ? color::accent : color::title, cw);
            s.put(px + cw, grid.y, "│", color::frame);
            s.put(px + cw, grid.y + 1, c + 1 < vis_cols ? "┼" : "┤", color::frame);
        }
        for (Int r = 0; r < vis_rows; ++r) {
            Int row = r0 + r, py = grid.y + 2 + r;
            std::string n = std::to_string(row);
            s.text(grid.x + hw - 1 - width_of(n), py, n, row == m_row ? color::accent : color::dim, hw - 1);
            s.put(grid.x + hw, py, "│", color::frame);
            for (Int c = 0; c < vis_cols; ++c) {
                Int col = c0 + c, px = grid.x + hw + 1 + c * (cw + 1);
                std::string txt = m_sheet.text(cell_name(row, col));
                Bool is_cur = row == m_row && col == m_col;
                auto st = is_cur ? color::sel : txt.empty() ? color::text : txt[0] == '#' ? color::err : (std::isdigit(static_cast<Byte>(txt[0])) || txt[0] == '-' || txt[0] == '.') ? color::num : color::str;
                if (is_cur) s.fill({px, py, cw, 1}, st);
                s.text(px + 1, py, txt, st, cw - 2);
                s.put(px + cw, py, "│", color::frame);
            }
        }

        if (ast.h > 0) {
            s.hline(ast.x, ast.y - 1, ast.w, "─", color::frame);
            s.text(ast.x + 2, ast.y - 1, " Árbol de la fórmula de " + cur + " ", color::title, ast.w - 4);
            try {
                auto f = m_sheet.formula(cur);
                if (f.empty()) s.text(ast.x, ast.y, "Esta celda no tiene fórmula.", color::dim, ast.w);
                else draw_tree(s, ast, f.tree_view(), 0, 0);
            } catch (const std::exception& e) {
                s.text(ast.x, ast.y, e.what(), color::err, ast.w);
            }
        }
    }

private:
    void set(const std::string& cell, const std::string& src) {
        m_sheet.set(cell, src);
        m_src[cell] = src;
    }

    SheetOf<Real> m_sheet;
    HashTableOf<std::string, std::string> m_src; // texto original de cada celda, para mostrar y reeditar la fórmula
    Int m_row = 1;
    Int m_col = 1;
    Bool m_show_ast = true;
};

struct Group {
    std::string title;
    std::vector<std::unique_ptr<ContainerTab>> tabs;
    std::size_t sel = 0;
};

enum class Mode { Normal, Input, Help };

class App {
public:
    App() {
        m_groups.resize(4);
        auto& lists = m_groups[0];
        lists.title = "Listas";
        lists.tabs.push_back(std::make_unique<VectorTab>());
        lists.tabs.push_back(std::make_unique<LinkedListTab<SortedLinkedList<Int>>>(
            "LinkedList", "Lista enlazada simple y ordenada: cada nodo apunta al siguiente."));
        lists.tabs.push_back(std::make_unique<LinkedListTab<SortedCircularLinkedList<Int>>>(
            "CircularList", "Lista circular ordenada: el último nodo apunta de vuelta al primero."));
        lists.tabs.push_back(std::make_unique<LinkedListTab<SortedDoubleLinkedList<Int>>>(
            "DoubleList", "Lista doblemente enlazada ordenada: cada nodo conoce al anterior y al siguiente."));
        lists.tabs.push_back(std::make_unique<LinkedListTab<SortedCircularDoubleLinkedList<Int>>>(
            "CircularDouble", "Lista doble circular: doble enlace y el último conecta con el primero."));

        auto& trees = m_groups[1];
        trees.title = "Árboles";
        trees.tabs.push_back(std::make_unique<HeapTab<MinHeap<Int>>>(
            "MinHeap", "Montículo mínimo: cada padre es <= que sus hijos; la raíz es el menor."));
        trees.tabs.push_back(std::make_unique<HeapTab<MaxHeap<Int>>>(
            "MaxHeap", "Montículo máximo: cada padre es >= que sus hijos; la raíz es el mayor."));
        trees.tabs.push_back(std::make_unique<SearchTreeTab<BinarySearchTree<Int>>>(
            "BinaryTree", "Árbol binario de búsqueda: izquierda < nodo < derecha."));
        trees.tabs.push_back(std::make_unique<SearchTreeTab<AVLSearchTree<Int>>>(
            "AVL", "BST autobalanceado: las alturas de los subárboles difieren a lo más en 1."));
        trees.tabs.push_back(std::make_unique<SearchTreeTab<BTreeOf<Int>>>(
            "BTree", "Árbol B*: páginas con varias claves ordenadas; reparte o divide al desbordarse."));
        trees.tabs.push_back(std::make_unique<BPlusTreeTab>());
        trees.tabs.push_back(std::make_unique<RTreeTab>());
        trees.tabs.push_back(std::make_unique<MerkleTab>());

        auto& tables = m_groups[2];
        tables.title = "Tablas";
        tables.tabs.push_back(std::make_unique<HashTableTab>());
        tables.tabs.push_back(std::make_unique<SpreadsheetTab>());

        auto& graphs = m_groups[3];
        graphs.title = "Grafos";
        graphs.tabs.push_back(std::make_unique<GraphTab>());

        m_log.push_back({"Bienvenido. Elige un container con ↑↓ y usa las teclas del panel Acciones. ? = ayuda"});
    }

    void run() {
        while (!m_quit) {
            auto [w, h] = terminal_size();
            Screen s(w, h);
            if (w < 60 || h < 18) {
                s.text(1, 1, "Ventana muy pequeña: agrándala a 60x18 o más.", color::accent, w - 2);
                s.text(1, 2, "q para salir", color::dim, w - 2);
                s.flush(std::cout);
                if (is_key(read_key(), K::Esc, 'q')) m_quit = true;
                continue;
            }
            draw(s);
            s.flush(std::cout);
            on_key(read_key());
        }
    }

private:
    std::vector<Group> m_groups;
    std::size_t m_group = 0;
    Bool m_main_focus = false;
    Mode m_mode = Mode::Normal;
    Char m_pending = 0;
    std::string m_prompt, m_input;
    std::deque<Msg> m_log;
    Bool m_quit = false;

    ContainerTab& tab() const {
        const auto& g = m_groups[m_group];
        return *g.tabs[g.sel];
    }

    void log(Msg m) {
        if (m.text.empty()) return;
        m.text = tab().name() + " › " + m.text;
        m_log.push_back(std::move(m));
        if (m_log.size() > 200) m_log.pop_front();
    }

    void execute(Char key, const std::string& input) {
        try {
            log(tab().run(key, input));
        } catch (const std::exception& e) {
            log({e.what(), false});
        }
    }

    void start_action(const Action& a) {
        if (a.prompt.empty()) return execute(a.key, "");
        m_mode = Mode::Input;
        m_pending = a.key;
        m_prompt = a.prompt;
        m_input = tab().initial_input(a.key);
    }

    void draw(Screen& s) {
        Int body_h = s.h() - 1;
        Int side_w = std::clamp(s.w() * 3 / 10, 28, 40);
        Int log_h = body_h >= 28 ? 7 : 5;
        draw_sidebar(s, {0, 0, side_w, body_h});
        draw_main(s, {side_w, 0, s.w() - side_w, body_h - log_h});
        draw_log(s, {side_w, body_h - log_h, s.w() - side_w, log_h});
        draw_keybar(s, s.h() - 1);
        if (m_mode == Mode::Input) draw_input(s);
        if (m_mode == Mode::Help) draw_help(s);
    }

    void draw_sidebar(Screen& s, Rect r) {
        auto actions = tab().actions();
        Int need = static_cast<Int>(actions.size()) + 2;
        for (const auto& g : m_groups)
            need += static_cast<Int>(g.tabs.size()) + 2;
        Bool collapse = need > r.h;
        Int y = r.y;
        for (std::size_t gi = 0; gi < m_groups.size(); ++gi) {
            const auto& g = m_groups[gi];
            Bool active = gi == m_group;
            Bool expanded = !collapse || active;
            Int h = expanded ? static_cast<Int>(g.tabs.size()) + 2 : 3;
            Rect pr{r.x, y, r.w, h};
            s.panel(pr, "[" + std::to_string(gi + 1) + "] " + g.title, active && !m_main_focus, color::hue(gi * 3 + 1));
            s.footer(pr, std::to_string(g.sel + 1) + " de " + std::to_string(g.tabs.size()), color::dim);
            for (std::size_t i = 0; i < g.tabs.size(); ++i) {
                if (!expanded && i != g.sel) continue;
                Int ry = expanded ? y + 1 + static_cast<Int>(i) : y + 1;
                Bool shown = active && i == g.sel;
                auto st = shown ? color::sel : color::text;
                if (shown) s.fill({r.x + 1, ry, r.w - 2, 1}, st);
                Int x = r.x + 1 + s.text(r.x + 1, ry, shown ? " ▶ " : "   ", st, 3);
                x += s.text(x, ry, g.tabs[i]->name(), st, r.w - 5);
                std::string sum = g.tabs[i]->summary();
                Int room = r.x + r.w - 3 - x;
                if (room > 4) {
                    Int sw = std::min(width_of(sum), room);
                    s.text(r.x + r.w - 2 - sw, ry, sum, shown ? st : color::dim, sw);
                }
            }
            y += h;
        }
        Rect ar{r.x, y, r.w, r.y + r.h - y};
        s.panel(ar, "Acciones", false, color::hue(6));
        for (std::size_t i = 0; i < actions.size() && static_cast<Int>(i) < ar.h - 2; ++i) {
            Int ay = ar.y + 1 + static_cast<Int>(i);
            s.text(ar.x + 2, ay, std::string(1, actions[i].key), color::key, 1);
            s.text(ar.x + 5, ay, actions[i].label, color::text, ar.w - 7);
        }
    }

    void draw_main(Screen& s, Rect r) {
        const auto& t = tab();
        s.panel(r, t.name() + " · " + t.summary(), m_main_focus);
        s.footer(r, m_main_focus ? " Esc: volver a la lista " : " Enter: entrar al panel ", color::dim);
        Rect in{r.x + 2, r.y + 1, r.w - 4, r.h - 2};
        s.text(in.x, in.y, t.about(), color::dim, in.w);
        Int top = 1;
        if (!t.legend().empty()) {
            s.text(in.x, in.y + 1, t.legend(), color::dim, in.w);
            top = 2;
        }
        t.render(s, {in.x, in.y + top + 1, in.w, in.h - top - 1});
    }

    void draw_log(Screen& s, Rect r) {
        s.panel(r, "Registro", false);
        Int lines = r.h - 2;
        Int start = std::max(0, static_cast<Int>(m_log.size()) - lines);
        for (Int i = start; i < static_cast<Int>(m_log.size()); ++i) {
            const auto& m = m_log[static_cast<std::size_t>(i)];
            Int y = r.y + 1 + i - start;
            s.text(r.x + 2, y, m.ok ? "✓" : "✗", m.ok ? color::ok : color::err, 1);
            s.text(r.x + 4, y, m.text, m.ok ? color::text : color::err, r.w - 6);
        }
    }

    void draw_keybar(Screen& s, Int y) {
        std::vector<std::pair<std::string, std::string>> keys;
        if (m_mode == Mode::Input) keys = {{"Enter", "confirmar"}, {"Esc", "cancelar"}, {"Retroceso", "borrar"}};
        else if (m_mode == Mode::Help) keys = {{"Esc", "cerrar ayuda"}};
        else if (m_main_focus)
            keys = {{"←↑↓→", tab().enter_action() ? "mover celda" : "desplazar"}, {"Esc", "volver a la lista"},
                    {"?", "ayuda"}, {"q", "salir"}};
        else
            keys = {{"↑↓", "elegir container"}, {"←→", "cambiar grupo"}, {"Enter", "entrar al panel"},
                    {"?", "ayuda"}, {"q", "salir"}};
        Int x = 1;
        for (std::size_t i = 0; i < keys.size(); ++i) {
            Int need = width_of(keys[i].second) + width_of(keys[i].first) + 5;
            if (x + need > s.w()) break;
            if (i > 0) x += s.text(x, y, " | ", color::frame, 3);
            x += s.text(x, y, keys[i].second + ": ", color::dim, s.w() - x);
            x += s.text(x, y, keys[i].first, color::key, s.w() - x);
        }
    }

    void draw_input(Screen& s) {
        Int w = std::min(72, s.w() - 6), h = 5;
        Rect r{(s.w() - w) / 2, (s.h() - h) / 2, w, h};
        s.fill(r);
        s.panel(r, m_prompt, true);
        s.footer(r, " Enter: confirmar · Esc: cancelar ", color::dim);
        Int x = r.x + 2 + s.text(r.x + 2, r.y + 2, "› ", color::accent, 2);
        auto gs = glyphs(m_input);
        auto room = static_cast<std::size_t>(r.w - 7);
        std::string shown;
        for (std::size_t i = gs.size() > room ? gs.size() - room : 0; i < gs.size(); ++i)
            shown += gs[i];
        x += s.text(x, r.y + 2, shown, color::text, static_cast<Int>(room));
        s.put(x, r.y + 2, " ", color::cursor);
    }

    void draw_help(Screen& s) {
        std::vector<std::pair<std::string, std::string>> rows = {
            {"", "Navegación"},
            {"↑ ↓  j k", "elegir container"},
            {"← →  h l", "cambiar de grupo (Listas, Árboles, Tablas, Grafos)"},
            {"1 2 3 4", "saltar a un grupo"},
            {"Enter  0", "entrar al panel principal"},
            {"←↑↓→", "dentro del panel: desplazar / mover celda"},
            {"Esc", "volver a la lista"},
            {"Tab", "alternar entre la lista y el panel"},
            {"q", "salir"},
            {"", ""},
            {"", "Acciones de " + tab().name()},
        };
        for (const auto& a : tab().actions())
            rows.push_back({std::string(1, a.key), a.label});
        Int w = std::min(64, s.w() - 4);
        Int h = std::min(static_cast<Int>(rows.size()) + 4, s.h() - 2);
        Rect r{(s.w() - w) / 2, (s.h() - h) / 2, w, h};
        s.fill(r);
        s.panel(r, "Ayuda", true);
        s.footer(r, " Esc: cerrar ", color::dim);
        for (Int i = 0; i < static_cast<Int>(rows.size()) && i < h - 4; ++i) {
            Int y = r.y + 2 + i;
            const auto& [k, d] = rows[static_cast<std::size_t>(i)];
            if (k.empty()) s.text(r.x + 2, y, d, color::accent, r.w - 4);
            else {
                s.text(r.x + 4, y, k, color::key, 10);
                s.text(r.x + 16, y, d, color::text, r.w - 18);
            }
        }
    }

    void move_selection(Int delta) {
        auto& g = m_groups[m_group];
        Int next = static_cast<Int>(g.sel) + delta;
        if (next >= 0 && next < static_cast<Int>(g.tabs.size())) {
            g.sel = static_cast<std::size_t>(next);
            return;
        }
    }

    void on_key(const KeyEvent& ev) {
        if (m_mode == Mode::Input) {
            if (ev.kind == K::Esc) m_mode = Mode::Normal;
            else if (ev.kind == K::Enter) {
                m_mode = Mode::Normal;
                execute(m_pending, m_input);
            } else if (ev.kind == K::Backspace) {
                while (!m_input.empty() && (static_cast<Byte>(m_input.back()) & 0xC0) == 0x80)
                    m_input.pop_back();
                if (!m_input.empty()) m_input.pop_back();
            } else if (ev.kind == K::Char && static_cast<Byte>(ev.ch) >= 32) m_input.push_back(ev.ch);
            return;
        }
        if (m_mode == Mode::Help) {
            if (ev.kind == K::Esc || ev.kind == K::Enter || (ev.kind == K::Char && (ev.ch == '?' || ev.ch == 'q')))
                m_mode = Mode::Normal;
            return;
        }

        if (ev.kind == K::Char) {
            if (ev.ch == 'q' || ev.ch == 3) {
                m_quit = true;
                return;
            }
            if (ev.ch == '?') {
                m_mode = Mode::Help;
                return;
            }
            if (ev.ch == '0') {
                m_main_focus = true;
                return;
            }
            if (ev.ch >= '1' && ev.ch < static_cast<Char>('1' + m_groups.size())) {
                m_group = static_cast<std::size_t>(ev.ch - '1');
                m_main_focus = false;
                return;
            }
            for (const auto& a : tab().actions())
                if (a.key == ev.ch) return start_action(a);
        }
        if (ev.kind == K::Tab) {
            m_main_focus = !m_main_focus;
            return;
        }

        if (m_main_focus) {
            if (ev.kind == K::Esc) m_main_focus = false;
            else if (ev.kind == K::Enter) {
                for (const auto& a : tab().actions())
                    if (a.key == tab().enter_action()) return start_action(a);
            } else if (!tab().navigate(ev)) {
                if (is_key(ev, K::Left, 'h')) tab().scroll(-4, 0);
                else if (is_key(ev, K::Right, 'l')) tab().scroll(4, 0);
                else if (is_key(ev, K::Up, 'k')) tab().scroll(0, -2);
                else if (is_key(ev, K::Down, 'j')) tab().scroll(0, 2);
            }
            return;
        }

        if (is_key(ev, K::Up, 'k')) move_selection(-1);
        else if (is_key(ev, K::Down, 'j')) move_selection(1);
        else if (is_key(ev, K::Left, 'h')) m_group = (m_group + m_groups.size() - 1) % m_groups.size();
        else if (is_key(ev, K::Right, 'l')) m_group = (m_group + 1) % m_groups.size();
        else if (ev.kind == K::Enter) m_main_focus = true;
    }
};

} // namespace

void RunTUI() {
    if (!isatty(STDIN_FILENO) || !isatty(STDOUT_FILENO)) {
        std::cerr << "La TUI requiere una terminal interactiva (TTY).\n";
        return;
    }
    TerminalGuard guard;
    App().run();
}

#ifndef CONTAINERS_GRAPH_H
#define CONTAINERS_GRAPH_H

#include "../core/GeneralNode.h"
#include "../core/traits.h"
#include "../core/traversalops.h"
#include "../hashing/hashtable.h"
#include "../lists/vector.h"
#include "../trees/Heap.h"
#include <cmath>
#include <fstream>
#include <istream>
#include <limits>
#include <mutex>
#include <optional>
#include <ostream>
#include <stdexcept>
#include <string>
#include <utility>

/**
 * Grafo ponderado con lista de adyacencia hecha con los contenedores del
 * proyecto. Los vértices tienen una clave y una posición `(x, y, z)`; las
 * aristas, un peso no negativo. Una arista no dirigida son dos aristas
 * dirigidas.
 * @tparam Traits Tipos de vértice, arista, almacenamiento y tabla clave ->
 * índice.
 * @tparam Ops Mixins de serialización, impresión y archivos.
 */
template <typename Traits, typename Ops = SerializableTraversalOps>
  requires GraphTraitsConcept<Traits>
class Graph : public Ops {
public:
  using vertex_type = typename Traits::vertex_type;
  using weight_type = typename Traits::weight_type;
  using Index = typename Traits::Index;
  using Vertex = typename Traits::Vertex;
  using Edge = typename Traits::Edge;
  using Vertices = typename Traits::Vertices;
  using Edges = typename Traits::Edges;
  using Lookup = typename Traits::Lookup;
  template <typename U> using Sequence = typename Traits::template Sequence<U>;

  /** Camino hallado por una búsqueda: claves de los vértices en orden, costo
   * total y vértices expandidos. */
  struct Path {
    Sequence<vertex_type> vertices;
    weight_type cost{};
    Bool found = false;
    Count expanded = 0;
  };

  /** Heurística de A*: distancia entre las posiciones de los vértices. Es
   * admisible si cada peso es al menos la distancia entre sus extremos. */
  struct EuclideanHeuristic {
    weight_type operator()(const Vertex &a, const Vertex &b) const {
      Real dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
      return static_cast<weight_type>(std::sqrt(dx * dx + dy * dy + dz * dz));
    }
  };

  /** Heurística nula: A* se comporta como Dijkstra. */
  struct ZeroHeuristic {
    weight_type operator()(const Vertex &, const Vertex &) const {
      return weight_type{};
    }
  };

private:
  Vertices m_vertices;
  Edges m_edges;
  Lookup m_index;
  Count m_alive = 0;

  /** Elemento de la cola de A*: costo estimado `f`, costo real `g` y vértice.
   */
  struct Open {
    weight_type f{}, g{};
    Index vertex = 0;
  };
  /** Va antes el de menor `f`; en empate, el de mayor `g` (más cerca de la
   * meta). */
  struct OpenLess {
    Bool operator()(const Open &a, const Open &b) const {
      return a.f < b.f || (a.f == b.f && a.g > b.g);
    }
  };
  using OpenQueue = Heap<HeapTraits<Open, OpenLess>>;

  template <typename U> static Sequence<U> filled(Index n, const U &value) {
    Sequence<U> items;
    items.reserve(static_cast<Count>(n));
    for (Index i = 0; i < n; ++i)
      items.push_back(value, 0);
    return items;
  }

  Index count() const { return static_cast<Index>(m_vertices.size()); }
  Vertex &vertex(Index i) { return m_vertices[static_cast<Count>(i)].value(); }
  const Vertex &vertex(Index i) const {
    return m_vertices[static_cast<Count>(i)].value();
  }
  Edge &edge(Index i) { return m_edges[static_cast<Count>(i)].value(); }
  const Edge &edge(Index i) const {
    return m_edges[static_cast<Count>(i)].value();
  }

  /** Índice del vértice @p key. @throws std::out_of_range si no existe. */
  Index index_of(const vertex_type &key) const {
    auto it = m_index.find(key);
    if (it == m_index.end())
      throw std::out_of_range("Graph: el vertice no existe");
    return it->second;
  }

  /** Índice de la arista viva `from -> to`, o -1. */
  Index find_edge(Index from, Index to) const {
    for (Index e = vertex(from).head; e >= 0; e = edge(e).next)
      if (edge(e).alive && edge(e).to == to)
        return e;
    return -1;
  }

  /** Agrega la arista dirigida `from -> to`, o cambia su peso si ya existe. */
  void link(Index from, Index to, weight_type weight) {
    if (Index e = find_edge(from, to); e >= 0) {
      edge(e).weight = weight;
      return;
    }
    Index id = static_cast<Index>(m_edges.size());
    m_edges.push_back(Edge{to, weight, -1, true}, 0);
    if (vertex(from).head < 0)
      vertex(from).head = id;
    else
      edge(vertex(from).tail).next = id;
    vertex(from).tail = id;
    ++m_alive;
  }

  /** Quita la arista dirigida `from -> to`; `false` si no había. */
  Bool unlink(Index from, Index to) {
    Index e = find_edge(from, to);
    if (e < 0)
      return false;
    edge(e).alive = false;
    --m_alive;
    return true;
  }

  Index insert_vertex(const vertex_type &key, Real x, Real y, Real z) {
    auto it = m_index.find(key);
    if (it != m_index.end()) {
      Vertex &v = vertex(it->second);
      v.x = x, v.y = y, v.z = z;
      return it->second;
    }
    Index id = count();
    m_vertices.push_back(Vertex{key, x, y, z, -1, -1}, 0);
    m_index[key] = id;
    return id;
  }

  void add_edge_at(Index a, Index b, weight_type weight, Bool directed) {
    if (weight < weight_type{})
      throw std::invalid_argument("Graph: el peso no puede ser negativo");
    link(a, b, weight);
    if (!directed && a != b)
      link(b, a, weight);
  }

  Path build_path(const Sequence<Index> &parent, Index goal, weight_type cost,
                  Count expanded) const {
    Path path;
    path.found = true;
    path.cost = cost;
    path.expanded = expanded;
    Sequence<Index> backwards;
    for (Index v = goal; v >= 0; v = parent[static_cast<Count>(v)].getValue())
      backwards.push_back(v, 0);
    for (Count i = backwards.size(); i-- > 0;)
      path.vertices.push_back(vertex(backwards[i].getValue()).key, 0);
    return path;
  }

  template <typename Heuristic>
  Path search_path(const vertex_type &from, const vertex_type &to,
                   Heuristic &&h) const {
    std::lock_guard lock(this->m_mutex);
    const Index start = index_of(from), goal = index_of(to);
    constexpr weight_type infinity = std::numeric_limits<weight_type>::max();
    auto best = filled<weight_type>(count(), infinity);
    auto parent = filled<Index>(count(), -1);
    OpenQueue open;
    auto at = [](auto &items, Index i) -> auto & {
      return items[static_cast<Count>(i)].value();
    };
    at(best, start) = weight_type{};
    open.push(Open{h(vertex(start), vertex(goal)), weight_type{}, start}, 0);
    Count expanded = 0;
    while (!open.empty()) {
      Open current = open.pop().getValue();
      if (current.g > at(best, current.vertex))
        continue;
      ++expanded;
      if (current.vertex == goal)
        return build_path(parent, goal, current.g, expanded);
      for (Index e = vertex(current.vertex).head; e >= 0; e = edge(e).next) {
        if (!edge(e).alive)
          continue;
        Index next = edge(e).to;
        weight_type g = current.g + edge(e).weight;
        if (g >= at(best, next))
          continue;
        at(best, next) = g;
        at(parent, next) = current.vertex;
        open.push(
            Open{static_cast<weight_type>(g + h(vertex(next), vertex(goal))), g,
                 next},
            0);
      }
    }
    Path none;
    none.expanded = expanded;
    return none;
  }

  void swap_members(Graph &other) noexcept {
    m_vertices.swap(other.m_vertices);
    m_edges.swap(other.m_edges);
    std::swap(m_index, other.m_index);
    std::swap(m_alive, other.m_alive);
  }

public:
  /** Crea un grafo vacío. */
  Graph() = default;

  /** Copia en profundidad @p other. */
  Graph(const Graph &other) {
    std::lock_guard lock(other.m_mutex);
    m_vertices = other.m_vertices;
    m_edges = other.m_edges;
    m_index = other.m_index;
    m_alive = other.m_alive;
  }

  /** Mueve el contenido de @p other, que queda vacío. */
  Graph(Graph &&other) noexcept { swap(other); }

  /** Asigna por copia o por movimiento (copy-and-swap). */
  Graph &operator=(Graph other) noexcept {
    swap(other);
    return *this;
  }

  /** Intercambia el contenido con @p other. */
  void swap(Graph &other) noexcept {
    if (this == &other)
      return;
    std::scoped_lock lock(this->m_mutex, other.m_mutex);
    swap_members(other);
  }

  /** Agrega el vértice @p key en (@p x, @p y, @p z); si ya existe, solo cambia
   * su posición. */
  void add_vertex(const vertex_type &key, Real x = 0, Real y = 0, Real z = 0) {
    std::lock_guard lock(this->m_mutex);
    insert_vertex(key, x, y, z);
  }

  /**
   * Agrega la arista `a -> b` (y `b -> a` si no es @p directed); si ya existe,
   * solo cambia su peso.
   * @throws std::out_of_range si falta un vértice.
   * @throws std::invalid_argument si @p weight es negativo.
   */
  void add_edge(const vertex_type &a, const vertex_type &b,
                weight_type weight = 1, Bool directed = false) {
    std::lock_guard lock(this->m_mutex);
    add_edge_at(index_of(a), index_of(b), weight, directed);
  }

  /**
   * Quita la arista `a -> b` (y `b -> a` si no es @p directed).
   * @return `false` si no había ninguna.
   * @throws std::out_of_range si falta un vértice.
   */
  Bool remove_edge(const vertex_type &a, const vertex_type &b,
                   Bool directed = false) {
    std::lock_guard lock(this->m_mutex);
    Index ia = index_of(a), ib = index_of(b);
    Bool removed = unlink(ia, ib);
    if (!directed && ia != ib)
      removed = unlink(ib, ia) || removed;
    return removed;
  }

  /** Indica si existe el vértice @p key. */
  [[nodiscard]] Bool has_vertex(const vertex_type &key) const {
    std::lock_guard lock(this->m_mutex);
    return m_index.contains(key);
  }

  /** Indica si existe la arista `a -> b`. @throws std::out_of_range si falta un
   * vértice. */
  [[nodiscard]] Bool has_edge(const vertex_type &a,
                              const vertex_type &b) const {
    std::lock_guard lock(this->m_mutex);
    return find_edge(index_of(a), index_of(b)) >= 0;
  }

  /** Peso de la arista `a -> b`, o nada si no existe. @throws std::out_of_range
   * si falta un vértice. */
  [[nodiscard]] std::optional<weight_type> weight(const vertex_type &a,
                                                  const vertex_type &b) const {
    std::lock_guard lock(this->m_mutex);
    Index e = find_edge(index_of(a), index_of(b));
    return e >= 0 ? std::optional<weight_type>(edge(e).weight) : std::nullopt;
  }

  /** Cantidad de aristas que salen de @p key. @throws std::out_of_range si no
   * existe. */
  [[nodiscard]] Count degree(const vertex_type &key) const {
    Count degree = 0;
    neighbors(key, [&](const vertex_type &, weight_type) { ++degree; });
    return degree;
  }

  /** Cantidad de vértices. */
  [[nodiscard]] Count vertex_count() const {
    std::lock_guard lock(this->m_mutex);
    return m_vertices.size();
  }
  /** Cantidad de aristas dirigidas vivas; una no dirigida cuenta dos. */
  [[nodiscard]] Count edge_count() const {
    std::lock_guard lock(this->m_mutex);
    return m_alive;
  }
  /** Indica si no hay vértices. */
  [[nodiscard]] Bool empty() const { return vertex_count() == 0; }

  /** Elimina todos los vértices y aristas. */
  void clear() {
    std::lock_guard lock(this->m_mutex);
    m_vertices.clear();
    m_edges.clear();
    m_index.clear();
    m_alive = 0;
  }

  /** Llama a @p func(vecino, peso) por cada arista que sale de @p key, en orden
   * de inserción, con el mutex tomado. */
  template <typename Func>
  void neighbors(const vertex_type &key, Func &&func) const {
    std::lock_guard lock(this->m_mutex);
    for (Index e = vertex(index_of(key)).head; e >= 0; e = edge(e).next)
      if (edge(e).alive)
        func(vertex(edge(e).to).key, edge(e).weight);
  }

  /**
   * Recorrido en anchura desde @p start; llama a @p func(clave) en cada vértice
   * alcanzado, con el mutex tomado.
   * @return Cantidad de vértices visitados.
   */
  template <typename Func>
  Count bfs(const vertex_type &start, Func &&func) const {
    std::lock_guard lock(this->m_mutex);
    auto seen = filled<Bool>(count(), false);
    Sequence<Index> queue;
    Index first = index_of(start);
    seen[static_cast<Count>(first)].value() = true;
    queue.push_back(first, 0);
    for (Count head = 0; head < queue.size(); ++head) {
      Index v = queue[head].getValue();
      func(vertex(v).key);
      for (Index e = vertex(v).head; e >= 0; e = edge(e).next) {
        auto &flag = seen[static_cast<Count>(edge(e).to)].value();
        if (!edge(e).alive || flag)
          continue;
        flag = true;
        queue.push_back(edge(e).to, 0);
      }
    }
    return queue.size();
  }

  /**
   * Recorrido en profundidad desde @p start con una pila explícita (sin
   * recursión); el orden es el de una recursión que visita primero la arista
   * más antigua. Llama a @p func(clave) con el mutex tomado.
   * @return Cantidad de vértices visitados.
   */
  template <typename Func>
  Count dfs(const vertex_type &start, Func &&func) const {
    std::lock_guard lock(this->m_mutex);
    auto seen = filled<Bool>(count(), false);
    Sequence<Index> stack;
    stack.push_back(index_of(start), 0);
    Count visited = 0;
    while (stack.size()) {
      Index v = stack[stack.size() - 1].getValue();
      stack.pop_back();
      auto &flag = seen[static_cast<Count>(v)].value();
      if (flag)
        continue;
      flag = true;
      ++visited;
      func(vertex(v).key);
      const Count base = stack.size();
      for (Index e = vertex(v).head; e >= 0; e = edge(e).next)
        if (edge(e).alive && !seen[static_cast<Count>(edge(e).to)].getValue())
          stack.push_back(edge(e).to, 0);
      for (Count i = base, j = stack.size(); i + 1 < j; ++i, --j)
        std::swap(stack[i].value(), stack[j - 1].value());
    }
    return visited;
  }

  /**
   * Camino de menor costo de @p from a @p to con A* y la heurística @p
   * h(`Vertex`, `Vertex`) -> peso. Es óptimo si @p h no sobreestima el costo
   * restante.
   */
  template <typename Heuristic>
  [[nodiscard]] Path astar(const vertex_type &from, const vertex_type &to,
                           Heuristic &&h) const {
    return search_path(from, to, std::forward<Heuristic>(h));
  }

  /** Camino de menor costo con A* y la distancia euclídea entre posiciones como
   * heurística. */
  [[nodiscard]] Path shortest_path(const vertex_type &from,
                                   const vertex_type &to) const {
    return search_path(from, to, EuclideanHeuristic{});
  }

  /** Camino de menor costo con Dijkstra (A* con heurística nula). */
  [[nodiscard]] Path dijkstra(const vertex_type &from,
                              const vertex_type &to) const {
    return search_path(from, to, ZeroHeuristic{});
  }

  /** Escribe cada vértice como `clave -> vecino(peso) ...`. */
  void print(std::ostream &os) const {
    std::lock_guard lock(this->m_mutex);
    for (Index v = 0; v < count(); ++v) {
      os << vertex(v).key << " ->";
      for (Index e = vertex(v).head; e >= 0; e = edge(e).next)
        if (edge(e).alive)
          os << ' ' << vertex(edge(e).to).key << '(' << edge(e).weight << ')';
      os << '\n';
    }
  }

  /** Escribe `GRAPH <vértices> <aristas>`, una línea `(clave,índice) x y z` por
   * vértice y `origen destino peso` por arista. */
  std::ostream &write_stream(std::ostream &os) const {
    std::lock_guard lock(this->m_mutex);
    os << "GRAPH " << m_vertices.size() << ' ' << m_alive << '\n';
    for (Index v = 0; v < count(); ++v)
      os << GeneralNode<vertex_type, Index>(vertex(v).key, v) << ' '
         << vertex(v).x << ' ' << vertex(v).y << ' ' << vertex(v).z << '\n';
    for (Index v = 0; v < count(); ++v)
      for (Index e = vertex(v).head; e >= 0; e = edge(e).next)
        if (edge(e).alive)
          os << v << ' ' << edge(e).to << ' ' << edge(e).weight << '\n';
    return os;
  }

  /** Lee el formato de `write_stream`; si el texto es inválido deja el stream
   * en fallo y el grafo sin cambios. */
  std::istream &read_stream(std::istream &is) {
    std::string tag;
    Count n = 0, m = 0;
    if (!(is >> tag >> n >> m) || tag != "GRAPH") {
      is.setstate(std::ios::failbit);
      return is;
    }
    Graph loaded;
    for (Count i = 0; i < n; ++i) {
      GeneralNode<vertex_type, Index> node;
      Real x, y, z;
      if (!(is >> node >> x >> y >> z) ||
          node.getRef() != static_cast<Index>(i) ||
          loaded.m_index.contains(node.getValue())) {
        is.setstate(std::ios::failbit);
        return is;
      }
      loaded.insert_vertex(node.getValue(), x, y, z);
    }
    for (Count j = 0; j < m; ++j) {
      Index a, b;
      weight_type w;
      if (!(is >> a >> b >> w) || a < 0 || b < 0 || a >= loaded.count() ||
          b >= loaded.count() || w < weight_type{}) {
        is.setstate(std::ios::failbit);
        return is;
      }
      loaded.link(a, b, w);
    }
    swap(loaded);
    return is;
  }

  /**
   * Escribe el grafo en formato VTK ASCII: los vértices son puntos (con el dato
   * `degree` y `on_path`, 1 si están en @p path) y las aristas, líneas con el
   * dato de celda `weight`; una no dirigida se escribe una sola vez.
   */
  std::ostream &write_vtk(std::ostream &os, const Path *path = nullptr) const {
    std::lock_guard lock(this->m_mutex);
    auto on_path = filled<Bool>(count(), false);
    if (path)
      for (Count i = 0; i < path->vertices.size(); ++i)
        if (auto it = m_index.find(path->vertices[i].getValue());
            it != m_index.end())
          on_path[static_cast<Count>(it->second)].value() = true;
    Sequence<Index> from, to;
    Sequence<weight_type> weights;
    for (Index v = 0; v < count(); ++v)
      for (Index e = vertex(v).head; e >= 0; e = edge(e).next) {
        Index w = edge(e).to;
        if (!edge(e).alive)
          continue;
        Index back = find_edge(w, v);
        if (back >= 0 && edge(back).weight == edge(e).weight && w < v)
          continue;
        from.push_back(v, 0);
        to.push_back(w, 0);
        weights.push_back(edge(e).weight, 0);
      }
    os << "# vtk DataFile Version 3.0\nGraph\nASCII\nDATASET POLYDATA\nPOINTS "
       << m_vertices.size() << " float\n";
    for (Index v = 0; v < count(); ++v)
      os << vertex(v).x << ' ' << vertex(v).y << ' ' << vertex(v).z << '\n';
    os << "LINES " << from.size() << ' ' << 3 * from.size() << '\n';
    for (Count i = 0; i < from.size(); ++i)
      os << "2 " << from[i].getValue() << ' ' << to[i].getValue() << '\n';
    os << "POINT_DATA " << m_vertices.size()
       << "\nSCALARS degree int 1\nLOOKUP_TABLE default\n";
    for (Index v = 0; v < count(); ++v) {
      Int degree = 0;
      for (Index e = vertex(v).head; e >= 0; e = edge(e).next)
        degree += edge(e).alive;
      os << degree << '\n';
    }
    os << "SCALARS on_path int 1\nLOOKUP_TABLE default\n";
    for (Index v = 0; v < count(); ++v)
      os << Int(on_path[static_cast<Count>(v)].getValue()) << '\n';
    os << "CELL_DATA " << from.size()
       << "\nSCALARS weight float 1\nLOOKUP_TABLE default\n";
    for (Count i = 0; i < weights.size(); ++i)
      os << weights[i].getValue() << '\n';
    return os;
  }

  /** Guarda el grafo en @p file en formato VTK. @throws std::runtime_error si
   * no se puede escribir. */
  void save_vtk(const std::string &file, const Path *path = nullptr) const {
    std::ofstream out(file, std::ios::trunc);
    if (!out)
      throw std::runtime_error("No se pudo crear " + file);
    write_vtk(out, path);
    if (!out)
      throw std::runtime_error("No se pudo escribir " + file);
  }
};

#endif // CONTAINERS_GRAPH_H

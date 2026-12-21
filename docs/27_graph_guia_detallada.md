# Guía Detallada de `Graph` (Grafo Ponderado)

> **Archivos involucrados**
> - Implementación principal: [`containers/graphs/Graph.h`](../containers/graphs/Graph.h)
> - Contenedores internos usados: [`containers/lists/vector.h`](../containers/lists/vector.h) (`Vector`), [`containers/hashing/hashtable.h`](../containers/hashing/hashtable.h) (`HashTable`), [`containers/trees/Heap.h`](../containers/trees/Heap.h) (`Heap`)
> - Traits y concepts: [`containers/core/traits.h`](../containers/core/traits.h) (`GraphTraits`, `GraphTraitsConcept`)
> - Alias público: [`containers/aliases.h`](../containers/aliases.h) (`GraphOf<V, W, Compare>`)
> - Mixins y concurrencia: [`containers/core/traversalops.h`](../containers/core/traversalops.h) (`SerializableTraversalOps`, `LockableOp`, `PrintableOp`, `ReadableOp`, `VisualOp`, `FileOp`)
> - Serialización: [`containers/core/container_stream.h`](../containers/core/container_stream.h) (`StreamWritable`, `StreamReadable`) y [`containers/core/GeneralNode.h`](../containers/core/GeneralNode.h)
> - Visualización en terminal: [`containers/visual/visualization.h`](../containers/visual/visualization.h) (`PrintableView`)
> - Visualización 3D externa (VTK / ParaView): [`view_vtk.py`](../view_vtk.py)
> - Interfaz interactiva: [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (`GraphTab`)

---

## 1. Estructura y Arquitectura

`Graph` es un **grafo ponderado con pesos no negativos** y posiciones 3D `(x, y, z)` por vértice, construido **íntegramente sobre los contenedores propios del proyecto** (sin usar `std::vector`, `std::unordered_map` ni `std::priority_queue`).

Su representación interna es una **lista de adyacencia basada en índices** (*forward-star* / lista enlazada en arreglo):
- Los vértices viven contiguos en un `Vector` (`m_vertices`), indexados de `0` a `V - 1`.
- Todas las aristas dirigidas viven contiguas en un `Vector` (`m_edges`); cada vértice guarda los índices `head` y `tail` de la cadena de aristas salientes, enlazadas por `edge.next`.
- Una `HashTable` (`m_index`, basada internamente en `AVLTree`) mapea cada clave `vertex_type` a su índice entero `Index`.
- Una arista **no dirigida** se almacena como **dos aristas dirigidas** (`a -> b` y `b -> a`).
- La eliminación de aristas usa **borrado lógico** (`edge.alive = false`), evitando invalidar índices en `m_edges`.

### 1.1 Diagrama de clases y composición

```mermaid
classDiagram
    class SerializableTraversalOps {
        #mutable recursive_mutex m_mutex
        +operator<<()
        +operator>>()
        +visualize()
        +save() / load()
    }
    class Graph~Traits, Ops~ {
        -Vertices m_vertices
        -Edges m_edges
        -Lookup m_index
        -Count m_alive
        +add_vertex(key, x, y, z)
        +add_edge(a, b, w, directed)
        +remove_edge(a, b, directed) Bool
        +neighbors(key, func)
        +bfs(start, func) Count
        +dfs(start, func) Count
        +astar(from, to, h) Path
        +shortest_path(from, to) Path
        +dijkstra(from, to) Path
        +print(os)
        +write_stream() / read_stream()
        +write_vtk() / save_vtk()
    }
    class Vertex {
        +V key
        +Real x, y, z
        +Index head
        +Index tail
    }
    class Edge {
        +Index to
        +W weight
        +Index next
        +Bool alive
    }
    class Path {
        +Sequence~vertex_type~ vertices
        +weight_type cost
        +Bool found
        +Count expanded
    }

    SerializableTraversalOps <|-- Graph
    Graph *-- Vertex : m_vertices (Vector)
    Graph *-- Edge : m_edges (Vector)
    Graph ..> Path : retorna
```

### 1.2 Traits, Concepts y Alias

En `containers/core/traits.h` (líneas 391–415):

```cpp
template <typename V, typename W = Real, typename Comparator = std::less<V>>
    requires ComparatorFor<Comparator, V> && std::is_arithmetic_v<W>
struct GraphTraits {
    using vertex_type = V;
    using weight_type = W;
    using Compare = Comparator;
    using Index = Offset;
    struct Vertex {
        V key{};
        Real x = 0, y = 0, z = 0;
        Index head = -1, tail = -1;
    };
    struct Edge {
        Index to = 0;
        W weight{};
        Index next = -1;
        Bool alive = true;
    };
    using Vertices = Vector<VectorTraits<Vertex>>;
    using Edges = Vector<VectorTraits<Edge>>;
    using Lookup = HashTable<HashTableTraits<V, Index, Comparator>>;
    template <typename U> using Sequence = Vector<VectorTraits<U>>;
};
```

- **`GraphTraitsConcept<Traits>`**: verifica `vertex_type`, `weight_type` aritmético, `Vertices`, `Edges`, `Index`.
- **Alias** (`containers/aliases.h`): `GraphOf<V, W = Real, Compare = std::less<V>>`.
- **Cola de prioridad de A\*/Dijkstra**: definida dentro de `Graph` como:
  ```cpp
  using OpenQueue = Heap<HeapTraits<Open, OpenLess>>;
  ```
  donde `OpenLess` ordena por menor `f` y, en empate, por **mayor `g`** (prefiere nodos más cercanos a la meta, reduciendo expansiones innecesarias).

---

## 2. Lógica, Invariantes y Complejidad

### 2.1 Decisiones de diseño e invariantes

1. **Claves únicas**: `add_vertex(key, x, y, z)` actualiza la posición `(x, y, z)` si `key` ya existe en `m_index`; nunca duplica vértices.
2. **Sin multi-aristas**: `link(from, to, w)` busca primero con `find_edge(from, to)` si ya existe una arista viva; si existe, **actualiza su peso** en lugar de duplicarla.
3. **Pesos no negativos**: `add_edge_at` lanza `std::invalid_argument` si `weight < 0` (garantía indispensable para la optimalidad de Dijkstra y A\*).
4. **Orden de inserción preservado**: cada vértice mantiene tanto `head` como `tail`, insertando nuevas aristas al final de su lista en $O(1)$. Así `neighbors`, `bfs` y `dfs` visitan vecinos en el orden exacto de inserción.
5. **Borrado lógico (`alive`)**: `unlink` marca `edge(e).alive = false` y decrementa `m_alive`. Todas las iteraciones filtran `if (!edge(e).alive) continue;`.
6. **Validación de vértices**: `index_of(key)` lanza `std::out_of_range` si la clave no existe.

### 2.2 Complejidad algorítmica

Sea $V$ el número de vértices, $E$ el número total de aristas almacenadas (vivas + borradas) y $d(u)$ el grado de salida de $u$:

| Operación | Complejidad Temporal | Notas |
| :--- | :--- | :--- |
| `add_vertex(k, x, y, z)` | $O(\log V)$ | Búsqueda/inserción en `Lookup` (`HashTable` sobre AVL). |
| `add_edge(a, b, w)` | $O(\log V + d(a))$ | Resuelve índices + recorre adyacencia de `a` para evitar duplicados. |
| `remove_edge(a, b)` | $O(\log V + d(a))$ | Marca `alive = false`. |
| `has_vertex` / `has_edge` / `weight` | $O(\log V)$ / $O(\log V + d(a))$ | Lookup + recorrido de lista saliente. |
| `neighbors(k, f)` / `degree(k)` | $O(\log V + d(k))$ | Recorre desde `head` siguiendo `next`. |
| `bfs(start, f)` | $O(\log V + V + E)$ | Cola basada en `Sequence<Index>` con cursor `head`. |
| `dfs(start, f)` | $O(\log V + V + E)$ | Pila explícita sin recursión; invierte lote de vecinos para igualar orden recursivo. |
| `astar` / `shortest_path` / `dijkstra` | $O((V + E) \log E)$ | Min-heap (`Heap`) con *lazy deletion* (`if (current.g > best[v]) continue`). |

---

## 3. Código a Detalle y Métodos Importantes

### 3.1 Inserción y enlace de aristas (`link`, `unlink`)

```cpp
void link(Index from, Index to, weight_type weight) {
    if (Index e = find_edge(from, to); e >= 0) {
        edge(e).weight = weight;
        return;
    }
    Index id = static_cast<Index>(m_edges.size());
    m_edges.push_back(Edge{to, weight, -1, true}, 0);
    if (vertex(from).head < 0) vertex(from).head = id;
    else edge(vertex(from).tail).next = id;
    vertex(from).tail = id;
    ++m_alive;
}
```

- Nótese que `Vector` almacena `GeneralNode<T, Ref>`, por lo que las llamadas pasan `0` como referencia (`push_back(..., 0)`) y los helpers `vertex(i)` / `edge(i)` encapsulan `m_vertices[i].value()`.
- En `add_edge_at(a, b, weight, directed)`: si `!directed && a != b` llama a `link(b, a, weight)` (evitando duplicar un lazo `a -> a`).

### 3.2 Recorrido en Anchura (`bfs`, líneas 319–337)

```cpp
template <typename Func> Count bfs(const vertex_type& start, Func&& func) const {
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
            auto& flag = seen[static_cast<Count>(edge(e).to)].value();
            if (!edge(e).alive || flag) continue;
            flag = true;
            queue.push_back(edge(e).to, 0);
        }
    }
    return queue.size();
}
```

- Usa `Sequence<Index>` como cola sin desplazamientos en memoria (avanzando un índice `head`).
- Marca `seen` al **encolar** (no al desencolar), garantizando que cada vértice entra a la cola a lo sumo una vez.

### 3.3 Recorrido en Profundidad Iterativo (`dfs`, líneas 344–365)

```cpp
const Count base = stack.size();
for (Index e = vertex(v).head; e >= 0; e = edge(e).next)
    if (edge(e).alive && !seen[static_cast<Count>(edge(e).to)].getValue())
        stack.push_back(edge(e).to, 0);
for (Count i = base, j = stack.size(); i + 1 < j; ++i, --j)
    std::swap(stack[i].value(), stack[j - 1].value());
```

- Evita desbordamiento de pila del sistema usando `Sequence<Index> stack`.
- Después de apilar los vecinos no visitados de `v`, **invierte el rango `[base, stack.size())`**. De este modo el primer vecino insertado queda en la cima de la pila y el orden de visita coincide exactamente con el de un DFS recursivo clásico.
- Como un vértice puede apilarse varias veces antes de ser visitado, verifica `if (flag) continue;` al desapilar.

### 3.4 Motor unificado de camino mínimo: A\* y Dijkstra (`search_path`, líneas 163–193)

Tanto `astar`, `shortest_path` (con `EuclideanHeuristic`) como `dijkstra` (con `ZeroHeuristic`) delegan en el mismo motor `search_path(from, to, h)`:

```cpp
template <typename Heuristic>
Path search_path(const vertex_type& from, const vertex_type& to, Heuristic&& h) const {
    std::lock_guard lock(this->m_mutex);
    const Index start = index_of(from), goal = index_of(to);
    constexpr weight_type infinity = std::numeric_limits<weight_type>::max();
    auto best = filled<weight_type>(count(), infinity);
    auto parent = filled<Index>(count(), -1);
    OpenQueue open;
    auto at = [](auto& items, Index i) -> auto& { return items[static_cast<Count>(i)].value(); };
    at(best, start) = weight_type{};
    open.push(Open{h(vertex(start), vertex(goal)), weight_type{}, start}, 0);
    Count expanded = 0;
    while (!open.empty()) {
        Open current = open.pop().getValue();
        if (current.g > at(best, current.vertex)) continue; // entrada obsoleta (lazy deletion)
        ++expanded;
        if (current.vertex == goal) return build_path(parent, goal, current.g, expanded);
        for (Index e = vertex(current.vertex).head; e >= 0; e = edge(e).next) {
            if (!edge(e).alive) continue;
            Index next = edge(e).to;
            weight_type g = current.g + edge(e).weight;
            if (g >= at(best, next)) continue;
            at(best, next) = g;
            at(parent, next) = current.vertex;
            open.push(Open{static_cast<weight_type>(g + h(vertex(next), vertex(goal))), g, next}, 0);
        }
    }
    Path none;
    none.expanded = expanded;
    return none;
}
```

- **Heurísticas integradas**:
  - `EuclideanHeuristic`: $\sqrt{(x_a-x_b)^2 + (y_a-y_b)^2 + (z_a-z_b)^2}$ (admisible si cada peso $\ge$ distancia euclídea entre extremos).
  - `ZeroHeuristic`: retorna `0`, reduciendo A\* a **Dijkstra**.
- **Reconstrucción (`build_path`)**: remonta `parent[v]` desde `goal` hasta `-1` y revierte el orden en `path.vertices`.
- **Métrica `expanded`**: cuenta cuántos vértices efectivos (no obsoletos) se expandieron, útil para comparar A\* vs Dijkstra.

### 3.5 Resumen de métodos públicos de `Graph`

| Método | Firma / Retorno | Descripción |
| :--- | :--- | :--- |
| `add_vertex(key, x, y, z)` | `void` | Crea vértice o actualiza su posición 3D. |
| `add_edge(a, b, w, directed)` | `void` | Crea o actualiza arista (`b->a` también si `!directed`). |
| `remove_edge(a, b, directed)` | `Bool` | Borrado lógico; `false` si no existía. |
| `has_vertex`, `has_edge` | `Bool` | Consultas de existencia. |
| `weight(a, b)` | `std::optional<W>` | Peso de la arista o `std::nullopt`. |
| `degree(key)` | `Count` | Grado de salida (vía `neighbors`). |
| `vertex_count()`, `edge_count()`, `empty()` | `Count` / `Bool` | Conteos de vértices y aristas vivas (`m_alive`). |
| `clear()` | `void` | Limpia `m_vertices`, `m_edges`, `m_index` y `m_alive`. |
| `neighbors(key, func)` | `void` | Invoca `func(vecino, peso)` por cada arista viva saliente. |
| `bfs(start, func)` / `dfs(start, func)` | `Count` | Recorridos completos desde `start`; retorna visitados. |
| `astar` / `shortest_path` / `dijkstra` | `Path` | Camino mínimo con heurística personalizada, euclídea o nula. |
| `print(os)` | `void` | Imprime lista de adyacencia `clave -> vecino(peso)`. |
| `write_stream` / `read_stream` | `ostream&` / `istream&` | Serialización textual `GRAPH <V> <E>`. |
| `write_vtk` / `save_vtk` | `ostream&` / `void` | Exportación 3D en VTK ASCII con camino opcional. |

---

## 4. Concurrencia

`Graph` hereda `LockableOp` mediante `SerializableTraversalOps`, obteniendo `mutable std::recursive_mutex m_mutex`.

- **Cobertura completa**: todos los métodos que leen o modifican el estado (`add_vertex`, `add_edge`, `remove_edge`, `has_vertex`, `has_edge`, `weight`, `vertex_count`, `edge_count`, `clear`, `neighbors`, `bfs`, `dfs`, `search_path`, `print`, `write_stream`, `write_vtk`) toman `std::lock_guard lock(this->m_mutex)`.
- **Reentrancia**: `degree()` llama a `neighbors()`, y `empty()` llama a `vertex_count()`. Además, los callbacks pasados a `neighbors`, `bfs`, `dfs` o una heurística de `astar` pueden consultar el mismo `Graph` (por ejemplo, `has_edge` o `weight`) sin deadlock gracias a `std::recursive_mutex`.
- **Copia y `swap` seguros**:
  - `Graph(const Graph& other)` bloquea `other.m_mutex`.
  - `swap(Graph& other)` usa `std::scoped_lock lock(this->m_mutex, other.m_mutex)`.
- **Carga atómica en `read_stream`**: construye y valida un `Graph loaded` local fuera del mutex y solo al final ejecuta `swap(loaded)`.

---

## 5. Mixins Usados

`Graph` hereda de `SerializableTraversalOps` (`containers/core/traversalops.h`):

```cpp
using SerializableTraversalOps = TraversalOps<
    PrintableOp, ReadableOp, VisualOp, FileOp
>;
```

| Mixin | Qué aporta a `Graph` | Cómo se resuelve |
| :--- | :--- | :--- |
| `LockableOp` | `mutable std::recursive_mutex m_mutex` | Base automática de `TraversalOps`. |
| `PrintableOp` | `operator<<(ostream&, const Graph&)` | Cumple `StreamWritable` → delega en `write_stream(os)`. |
| `ReadableOp` | `operator>>(istream&, Graph&)` | Cumple `StreamReadable` → delega en `read_stream(is)`. |
| `VisualOp` | `visualize(os)` | No tiene `tree_view()`, `table_view()` ni `begin()/end()`, pero sí cumple `visual::PrintableView` (`print(os)`) → `visualize(os)` llama a `self.print(os)`. |
| `FileOp` | `save(path)`, `load(path)` | Habilitados por `StreamWritable` / `StreamReadable`. |

---

## 6. Persistencia

### 6.1 Persistencia textual (`write_stream`, `read_stream`, `save`, `load`)

- **Formato**:
  ```text
  GRAPH <num_vertices> <num_aristas_vivas>
  (clave_0,0) x0 y0 z0
  (clave_1,1) x1 y1 z1
  ...
  origen destino peso
  ```
- **`write_stream(os)`** (líneas 397–407): usa `GeneralNode<vertex_type, Index>(key, v)` para serializar las claves de forma segura (con comillas y escapes si `vertex_type` es `std::string` con espacios o delimitadores), seguido de `x y z`. Luego escribe cada arista viva como `v to weight`.
- **`read_stream(is)`** (líneas 410–439): valida la etiqueta `"GRAPH"`, comprueba que los índices de vértices sean `0..n-1` sin claves duplicadas, verifica `0 <= a, b < count()` y `w >= 0` en cada arista, y al finalizar intercambia con `swap(loaded)`. Ante cualquier error marca `failbit` y conserva el grafo original intacto.
- **`save(path)` / `load(path)`**: provistos por `FileOp`.

### 6.2 Exportación 3D en VTK (`write_vtk`, `save_vtk`)

- **`write_vtk(os, const Path* path = nullptr)`** (líneas 445–484):
  - Genera un `DATASET POLYDATA` VTK 3.0 ASCII.
  - **`POINTS`**: coordenadas `(x, y, z)` de cada vértice.
  - **`LINES`**: aristas vivas. Para evitar duplicar líneas en grafos no dirigidos, si existe arista inversa `back = find_edge(w, v)` con el mismo peso y `w < v`, la omite (escribe cada arista no dirigida una sola vez).
  - **`POINT_DATA`**: dos escalares por vértice: `degree` (grado de salida) y `on_path` (`1` si el vértice pertenece al `Path*` pasado, `0` si no).
  - **`CELL_DATA`**: escalar `weight` (float) por cada línea/arista.
- **`save_vtk(file, path)`**: guarda en disco (ej. `graph.vtk`).
- **Visualización con `view_vtk.py`**: ParaView (`make view`) abre `graph.vtk` en modo `Wireframe` con esferas en los puntos, coloreado por `('POINTS', 'on_path')` para resaltar el camino mínimo hallado por A\*/Dijkstra.

---

## 7. Print y Visualización

`Graph` define su método `print(std::ostream& os)` (líneas 386–394):

```cpp
void print(std::ostream& os) const {
    std::lock_guard lock(this->m_mutex);
    for (Index v = 0; v < count(); ++v) {
        os << vertex(v).key << " ->";
        for (Index e = vertex(v).head; e >= 0; e = edge(e).next)
            if (edge(e).alive) os << ' ' << vertex(edge(e).to).key << '(' << edge(e).weight << ')';
        os << '\n';
    }
}
```

- **Salida ejemplo**:
  ```text
  A -> B(2) C(2.5)
  B -> A(2) D(2.5) F(4)
  ```
- **Formas de salida**:
  1. `graph.print(std::cout);` o `graph.visualize(std::cout);` → tabla legible de listas de adyacencia (`PrintableView` en `VisualOp`).
  2. `std::cout << graph;` → formato serializado `GRAPH <V> <E>...` (`PrintableOp`).

---

## 8. Inserción en `Tui.cpp` (`GraphTab`)

En [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (líneas 728–1016), `Graph` tiene una de las vistas más ricas de la TUI mediante `GraphTab` (subclase de `ContainerTab`).

### 8.1 Estado inicial y registro
- **Contenedor interno**: `GraphOf<std::string> m_graph;`
- **Estado auxiliar de UI**:
  - `std::vector<VInfo> m_vertices;` (`{key, x, y}`) para conocer las coordenadas 2D al proyectar el mapa y listar la tabla.
  - `std::vector<std::string> m_highlight;` y `Bool m_is_path = false;` para resaltar los vértices visitados por BFS/DFS o las aristas/vértices del camino mínimo de A\*.
  - `std::string m_last_info;` para mostrar el resumen de la última consulta (ej. `A* A → B → D → E  [costo 6.7]`).
- **Grafo precargado**: 6 vértices `A(0,0)`, `B(2,0)`, `C(1,2)`, `D(4,1)`, `E(5,3)`, `F(6,0)` con 6 aristas no dirigidas ponderadas.
- **Registro en `App::App()`** (líneas 1312–1314): crea el grupo `[4] Grafos`:
  ```cpp
  auto& graphs = m_groups[3];
  graphs.title = "Grafos";
  graphs.tabs.push_back(std::make_unique<GraphTab>());
  ```

### 8.2 Acciones interactivas (`actions()` y `run()`)

| Tecla | Etiqueta | Entrada esperada | Operación ejecutada |
| :---: | :--- | :--- | :--- |
| `v` | Agregar vértice | `nombre [x y]` | `add_v(nombre, x, y)` → inserta o mueve en `m_graph` y `m_vertices` |
| `a` | Agregar arista | `origen destino [peso] [d]` | `m_graph.add_edge(u, v, w, directed)` (`d` la hace dirigida) |
| `d` | Quitar arista | `origen destino [d]` | `m_graph.remove_edge(u, v, directed)` |
| `b` | BFS desde vértice | `vertice` | `m_graph.bfs(start, ...)`, guarda orden en `m_highlight` |
| `f` | DFS desde vértice | `vertice` | `m_graph.dfs(start, ...)`, guarda orden en `m_highlight` |
| `p` | Camino mínimo (A\*) | `origen destino` | `m_graph.shortest_path(u, v)`, guarda camino en `m_highlight` y marca `m_is_path = true` |
| `c` | Vaciar | *(ninguna)* | Limpia `m_graph`, `m_vertices`, `m_highlight` y `m_last_info` |

### 8.3 Renderizado dual: Mapa Braille 2D + Tabla de Adyacencia (`render`, `draw_map`, `draw_table`)

`GraphTab::render` divide el panel principal en tres zonas:
1. **Cabecera de resultado (`m_last_info`)**: si hubo un BFS, DFS o A\*, imprime el resultado en `color::accent`.
2. **Mapa espacial 2D en caracteres Braille (`draw_map`, líneas 873–950)**:
   - Calcula el *bounding box* de todos los vértices y escala sus coordenadas `(x, y)` a una rejilla de subpíxeles de resolución `2×4` por celda de terminal (caracteres Unicode Braille `U+2800..U+28FF`).
   - Traza cada arista usando el **algoritmo de líneas de Bresenham** sobre el mapa de bits Braille (`bit[4][2]`). Si la arista pertenece al último camino de A\* (`on_path`), marca las celdas como `hot` para pintarlas en `color::accent`.
   - Coloca la etiqueta del peso en el punto medio de la arista y, si es dirigida (`!m_graph.has_edge(nb, v.key)`), calcula el octante del ángulo con `atan2` para dibujar una flecha direccional (`→ ↗ ↑ ↖ ← ↙ ↓ ↘`) al 75% del tramo.
   - Finalmente superpone cada vértice como `●clave` (resaltado si está en `m_highlight`).
3. **Tabla de adyacencia inferior (`draw_table`, líneas 953–991)**:
   - Muestra columnas `Vértice`, `Pos` `(x,y)` y `Vecinos (peso)` consultando `m_graph.neighbors(...)`, con soporte de desplazamiento `(m_sx, m_sy)` y resaltado de vértices/aristas en `m_highlight`.

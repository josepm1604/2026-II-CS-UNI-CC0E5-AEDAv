# `Graph` (grafo ponderado)

Código: `containers/graphs/Graph.h`. Traits en `containers/core/traits.h` (`GraphTraits`, `GraphTraitsConcept`). Alias: `GraphOf<V, W, Compare>` en `containers/aliases.h`. Demo: `./main graph`.

## 1. Representación

Lista de adyacencia hecha con los contenedores del proyecto, sin `std::vector` ni `std::map`:

| Parte | Tipo | Contenido |
|---|---|---|
| `m_vertices` | `Vector<VectorTraits<Vertex>>` | clave, posición `(x, y, z)`, `head`/`tail` de su lista de aristas |
| `m_edges` | `Vector<VectorTraits<Edge>>` | `to`, `weight`, `next`, `alive` |
| `m_index` | `HashTable<HashTableTraits<V, Index>>` | clave del vértice -> índice (un AVL por dentro) |

Las aristas que salen de un vértice forman una lista enlazada por índices (`head` -> `next` -> ... -> `tail`), en el orden en que se agregaron. Una arista no dirigida son dos aristas dirigidas. Quitar una arista la marca `alive = false`.

Reglas: no hay pesos negativos (lanza `std::invalid_argument`); si la arista ya existe, `add_edge` solo cambia el peso; un vértice inexistente lanza `std::out_of_range`.

## 2. Operaciones

| Método | Qué hace |
|---|---|
| `add_vertex(clave, x, y, z)` | agrega el vértice; si existe, cambia su posición |
| `add_edge(a, b, peso, dirigida)` | agrega la arista (y su inversa si no es dirigida) |
| `remove_edge(a, b, dirigida)` | la quita; `false` si no había |
| `has_vertex`, `has_edge`, `weight`, `degree` | consultas (`weight` devuelve `std::optional`) |
| `neighbors(clave, f)` | llama a `f(vecino, peso)` en orden de inserción |
| `bfs(inicio, f)`, `dfs(inicio, f)` | recorridos; devuelven cuántos vértices visitaron |
| `astar(a, b, heurística)`, `shortest_path`, `dijkstra` | camino de menor costo |
| `write_vtk`, `save_vtk` | exportación a ParaView |
| `save`, `load`, `<<`, `>>` | persistencia |

`bfs` usa una cola sobre un `Vector` con un índice de cabeza; `dfs`, una pila explícita (sin recursión, así que no desborda la pila en grafos largos). Los dos visitan cada vértice una vez.

## 3. Búsqueda A*

`astar(origen, meta, h)` mantiene una cola de prioridad `Heap<HeapTraits<Open, OpenLess>>` con elementos `(f, g, vértice)` donde `f = g + h(v, meta)`.

1. Se pone el origen con `g = 0`.
2. Se saca el de menor `f`. Si su `g` es mayor que el mejor `g` conocido del vértice, es una entrada vieja y se descarta.
3. Si es la meta, se reconstruye el camino siguiendo los padres.
4. Si no, para cada arista viva se calcula `g' = g + peso`; si mejora el `g` conocido del vecino, se guarda el padre y se agrega a la cola.

Como se permite volver a encolar un vértice cuando mejora su `g`, el resultado es óptimo con cualquier heurística **admisible** (no sobreestima el costo restante), aunque no sea consistente.

- `shortest_path` usa `EuclideanHeuristic`: distancia entre las posiciones de los vértices. Es admisible si cada peso es al menos la distancia entre sus extremos.
- `dijkstra` usa `ZeroHeuristic` (`h = 0`): sirve cuando los vértices no tienen posición útil.
- Se puede pasar cualquier objeto invocable `h(const Vertex&, const Vertex&) -> W`.

`Path` trae `vertices` (claves en orden), `cost`, `found` y `expanded` (vértices sacados de la cola, para comparar heurísticas). Sin camino, `found` es `false`.

Costo: `O((V + E) log V)` con el heap.

## 4. Concurrencia

`Graph` hereda `LockableOp`; todos los métodos públicos toman el mutex recursivo, así que se pueden agregar vértices y aristas mientras otros hilos buscan. Las funciones que reciben un callback (`neighbors`, `bfs`, `dfs`) lo llaman con el mutex tomado: no deben bloquearse esperando a otro hilo que use el mismo grafo. La demo (`TestGraphRace`) agrega aristas desde varios hilos mientras otros hacen `dijkstra` y `bfs`.

## 5. Persistencia

`write_stream` / `read_stream` (usados por `<<`, `>>`, `save` y `load`):

```
GRAPH <vértices> <aristas dirigidas>
(clave,0) x y z
(clave,1) x y z
...
origen destino peso
...
```

Las claves usan el mismo formato de `GeneralNode`, así que las cadenas con comas, paréntesis o espacios se entrecomillan. Al leer se arma un grafo temporal y solo si todo es válido reemplaza al actual; rechaza encabezado incorrecto, vértices repetidos, índices fuera de rango, pesos negativos y texto truncado.

## 6. Visualización

- `visualize(os)` / `print(os)`: `clave -> vecino(peso) ...` por vértice.
- **VTK** (`write_vtk(os, &camino)` o `save_vtk(archivo, &camino)`): formato *legacy* ASCII `POLYDATA`. Los vértices son `POINTS` (usan `x y z`) y las aristas `LINES` (una sola por par si es no dirigida). Datos: `degree` y `on_path` (1 si el vértice está en el camino pasado) por punto, y `weight` por arista.

Para verlo: abrir el `.vtk` en ParaView, *Apply*, representación *Surface* o *Wireframe*, y colorear por `on_path`. La demo escribe `graph.vtk` en el directorio actual (está en `.gitignore`).

## 7. Uso

```cpp
GraphOf<std::string> g;
g.add_vertex("A", 0, 0);
g.add_vertex("B", 3, 4);
g.add_edge("A", "B", 5);
auto camino = g.shortest_path("A", "B");   // A*
g.save_vtk("grafo.vtk", &camino);
g.save("grafo.txt");
```

## 8. Traits, concepts y mixins

### Traits (`GraphTraits`)

```cpp
template <typename V, typename W = Real, typename Comparator = std::less<V>>
    requires ComparatorFor<Comparator, V> && std::is_arithmetic_v<W>
struct GraphTraits {
    using vertex_type = V;   using weight_type = W;   using Compare = Comparator;
    using Index = std::ptrdiff_t;
    struct Vertex { V key; Real x, y, z; Index head, tail; };
    struct Edge   { Index to; W weight; Index next; Bool alive; };
    using Vertices = Vector<VectorTraits<Vertex>>;
    using Edges    = Vector<VectorTraits<Edge>>;
    using Lookup   = HashTable<HashTableTraits<V, Index, Comparator>>;
    template <typename U> using Sequence = Vector<VectorTraits<U>>;
};
```

`Sequence<U>` es la secuencia que usan los algoritmos para sus tablas temporales (visitados, costos, padres, cola, pila) y para `Path::vertices`. Cambiar `Vertices`, `Edges` o `Lookup` cambia el almacenamiento sin tocar `Graph`.

### Concepts

| Concept | Qué exige |
|---|---|
| `ComparatorFor<Comp, V>` | orden estricto débil sobre las claves (lo usa el índice) |
| `GraphTraitsConcept` | `vertex_type`, `weight_type` aritmético, `Vertices`, `Edges` e `Index` |
| `HeapTraitsConcept` | lo usa la cola de A* (`Heap<HeapTraits<Open, OpenLess>>`) |
| `container_stream::StreamWritable` / `StreamReadable` | `write_stream`/`read_stream`, que habilitan `<<`, `>>`, `save` y `load` |
| `visual::PrintableView` | `print(os)`, que habilita `visualize` |

`Graph` declara `requires GraphTraitsConcept<Traits>`.

### Mixins (`Ops`)

Por defecto `Ops = SerializableTraversalOps`: `LockableOp` (el mutex), `PrintableOp`, `ReadableOp`, `VisualOp` y `FileOp`. No tiene iteradores, así que no hereda `call`/`rcall`; se recorre con `neighbors`, `bfs` y `dfs`. `save_records` no aplica (no hay pares `id valor`).

## 9. Concurrencia en detalle

- Un mutex recursivo por grafo (`LockableOp`). **Todos** los métodos públicos lo toman, también los de solo lectura y las búsquedas completas (`shortest_path`, `dijkstra`, `astar`, `bfs`, `dfs`): una búsqueda ve un grafo consistente de principio a fin.
- Se pueden agregar vértices y aristas mientras otros hilos buscan: la búsqueda espera a que termine la escritura en curso y viceversa.
- Los callbacks (`neighbors`, `bfs`, `dfs`) se llaman con el mutex tomado. Pueden usar el mismo grafo (el mutex es recursivo) pero no deben esperar a otro hilo que lo use.
- La copia toma el mutex del origen; `swap` toma los dos con `std::scoped_lock`. El estado temporal de una búsqueda (cola, costos, padres) es local a la llamada: no se comparte entre hilos.
- La demo `TestGraphRace` agrega 3998 aristas desde 5 hilos mientras 2 hilos hacen `shortest_path` y `bfs` sin parar; al final comprueba que no se perdió ninguna arista y que el camino de punta a punta cuesta lo esperado.

## 10. Detalles de implementación

- Un vértice guarda `head` y `tail` de su lista de aristas; agregar una arista es `O(grado)` (primero se busca si ya existe) y enlazarla es `O(1)` gracias a `tail`.
- `remove_edge` marca `alive = false`: el espacio no se recupera, pero los índices de las demás aristas no cambian.
- `bfs`/`dfs`/A* usan tablas del tamaño del grafo creadas en cada llamada (`O(V)` memoria).
- `dfs` apila los vecinos de cada vértice en orden inverso para que el orden de visita sea el de la recursión clásica (la arista más antigua primero).
- A* acepta pesos de cualquier tipo aritmético; usa `std::numeric_limits<W>::max()` como "infinito".

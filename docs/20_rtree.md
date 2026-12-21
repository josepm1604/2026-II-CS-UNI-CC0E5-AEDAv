# `RTree` (árbol R)

Código: `containers/trees/RTree.h`. Traits en `containers/core/traits.h` (`RTreeTraits`, `RTreeTraitsConcept`). Alias: `RTreeOf<Coordinate, Order>` en `containers/aliases.h`. Demo: `./main rtree`.

## 1. Qué es

Un índice espacial: guarda **rectángulos** del plano, cada uno con una referencia (`Ref`), y responde rápido "qué rectángulos tocan esta ventana" y "cuál está más cerca de este punto". Es un árbol balanceado como el B, pero sus claves son rectángulos que pueden solaparse.

- `Rect<Coord>`: `minx, miny, maxx, maxy` con `area`, `united`, `enlargement`, `intersects`, `contains`, `distance2`.
- Cada nodo tiene hasta `capacity = Order` entradas (`Order >= 4`) y, salvo la raíz, al menos `min_fill = capacity / 2`.
- En una hoja, la entrada es `(rectángulo, ref)`. En un interno, `(rectángulo que envuelve al hijo, hijo)`.
- Todas las hojas están a la misma altura. Un rectángulo interno es exactamente el que envuelve a su hijo.

## 2. Algoritmos

**Insertar** (`RTreeNode::insert`, Guttman):

1. Bajar por el hijo cuyo rectángulo **menos crece** al incluir el nuevo (en empate, el de menor área).
2. Agregar en la hoja.
3. Al volver, actualizar el rectángulo de cada hijo del camino.
4. Si un nodo supera `capacity`, dividirlo y subir el nodo nuevo al padre; si se divide la raíz, el árbol crece un nivel.

**División cuadrática** (`split`): elige como semillas el par de entradas que más espacio muerto desperdicia al juntarse (`área(unión) - área(a) - área(b)`), y reparte el resto según a qué grupo agranda menos (en empate: menor área, luego menos entradas). Si un grupo necesita todas las que quedan para llegar a `min_fill`, se las lleva.

**Buscar** (`search(ventana, f)`): entra solo en los hijos cuyo rectángulo se solapa con la ventana y llama a `f(rectángulo, ref)` por cada hoja que se solape. Devuelve cuántas encontró. `count` y `contains(rect, ref)` se apoyan en ella.

**Vecino más cercano** (`nearest(x, y)`): recorre el árbol con poda por `distance2` al cuadrado: no entra en un hijo si su rectángulo ya está más lejos que la mejor entrada hallada. Devuelve `std::optional<Node>`.

**Eliminar** (`remove(rect, ref)`): busca por los rectángulos que contienen a `rect`, quita la entrada y vuelve a ajustar los rectángulos. Los nodos que quedan con menos de `min_fill` se **disuelven**: sus entradas de hoja se reinsertan al final. Si la raíz queda con un solo hijo, el árbol pierde un nivel.

El costo típico es `O(log n)` por inserción y por búsqueda estrecha; en el peor caso una ventana puede recorrer muchas ramas porque los rectángulos se solapan.

## 3. Concurrencia

`RTree` hereda `LockableOp`; `insert`, `remove`, `search`, `count`, `nearest`, `bounds`, `size`... toman el mutex recursivo. `search` llama al callback con el mutex tomado. La demo (`TestRTreeRace`) inserta desde varios hilos mientras otros buscan ventanas y vecinos.

## 4. Persistencia

`write_stream` / `read_stream` (usados por `<<`, `>>`, `save`, `load`):

```
RTREE <n>
(minx miny maxx maxy,ref)
...
```

Al leer se reinsertan las entradas, así que la forma del árbol puede cambiar pero no su contenido. Rechaza encabezado incorrecto, rectángulos invertidos y texto truncado, y en ese caso el árbol no cambia. La copia es profunda y el move es `noexcept`.

## 5. Visualización

- `print_tree(os)`: cada nodo muestra su rectángulo `[minx miny maxx maxy]` y, si es hoja, los ids de sus entradas.
- **VTK** (`write_vtk(os, gap)` / `save_vtk(archivo, gap)`): formato legacy ASCII `POLYDATA` con un `POLYGON` por entrada y por nodo. El dato de celda `level` vale 0 para las entradas, 1 para los rectángulos de las hojas y crece hacia la raíz. Cada nivel se dibuja `gap` más arriba en z, así que los niveles se ven apilados.

Para verlo: abrir el `.vtk` en ParaView, *Apply*, representación *Surface With Edges*, colorear por `level` y bajar la opacidad. La demo escribe `rtree.vtk` en el directorio actual (está en `.gitignore`).

## 6. Comprobación

`validate()` revisa el mínimo y máximo de entradas por nodo, que cada rectángulo interno sea exactamente el que envuelve a su hijo, que la raíz interna tenga al menos dos hijos, la altura uniforme de las hojas y que el total de entradas coincida con `size()`. La demo compara ventanas y vecino más cercano contra una búsqueda lineal tras insertar y tras eliminar, en órdenes 4, 5 y 9.

## 7. Uso

```cpp
RTreeOf<Real> tree;
tree.insert({0, 0, 2, 2}, 1);
tree.insert_point(5, 5, 2);
tree.search({0, 0, 3, 3}, [](const auto& rect, Ref id) { std::cout << id << '\n'; });
auto cerca = tree.nearest(4.8, 5.1);            // std::optional<Node>
tree.save_vtk("rtree.vtk");
```

## 8. Estructura de los nodos

`RTreeNode<Traits>` es una sola clase para hojas e internos:

- `m_entries`: `std::vector<Entry>`; cada `Entry` tiene el rectángulo, la `ref` (solo en hojas) y el `child` (`unique_ptr`, solo en internos).
- `m_capacity` (máximo de entradas), `m_leaf`.
- `min_fill() = capacity / 2`. Con `Order >= 4` es al menos 2, y una división de `capacity + 1` entradas siempre deja a cada grupo con el mínimo.

El árbol guarda la raíz **por valor**; cuando se divide, `grow` mueve su contenido a un hijo izquierdo nuevo (así `move` y `swap` solo intercambian vectores).

**Elegir hijo** (`choose`): el de menor crecimiento de área (`enlargement`), y en empate el de menor área.

**Reinserción:** al eliminar, las entradas de hoja de los nodos disueltos se reinsertan con `place` (la inserción sin tocar `size()`), así todas las hojas conservan la misma altura. `condense_root` hace que la raíz interna con un solo hijo adopte su contenido.

## 9. Traits, concepts y mixins

### Traits (`RTreeTraits`)

```cpp
template <typename Coordinate = Real, std::size_t Order = 4, typename R = Ref>
    requires std::is_arithmetic_v<Coordinate> && (Order >= 4)
struct RTreeTraits {
    using coord_type = Coordinate;
    using value_type = Rect<Coordinate>;
    using ref_type = R;
    using Node = GeneralNode<value_type, R>;     // lo que devuelve `nearest`
    using Index = std::ptrdiff_t;
    using Page = RTreeNode<RTreeTraits>;
    template <typename U> using Sequence = Vector<VectorTraits<U>>;
    static constexpr Index order = Order;
};
```

### Concepts

| Concept | Qué exige |
|---|---|
| `RTreeTraitsConcept` | `value_type`, `ref_type`, `coord_type` aritmético, `Node`, `Index` y `order >= 4` |
| `RTreeNodeConcept` | el nodo sabe `insert` (devuelve el hermano creado), `mbr`, `size`, `height`, `grow`, `reset`, `swap`, construirse con `(capacidad, hoja)` y copiarse |
| `container_stream::StreamWritable` / `StreamReadable` | `write_stream`/`read_stream`: habilitan `<<`, `>>`, `save` y `load` |

`RTree` declara `requires RTreeTraitsConcept<Traits> && RTreeNodeConcept<typename Traits::Page>`.

### Mixins (`Ops`)

Por defecto `SerializableTraversalOps` (`LockableOp`, `PrintableOp`, `ReadableOp`, `VisualOp`, `FileOp`). No hay iteradores ni orden natural: el árbol se consulta con `search`, `count`, `nearest` y `contains`.

## 10. Concurrencia en detalle

- Un mutex recursivo por árbol (`LockableOp`). Lo toman `insert`, `insert_point`, `remove`, `search`, `count`, `contains`, `nearest`, `bounds`, `size`, `empty`, `height`, `validate`, `clear`, `write_stream`, `read_stream`, `write_vtk` y `print_tree`.
- `search` llama al callback con el mutex tomado; es recursivo, así que el callback puede consultar el mismo árbol, pero no debe esperar a otro hilo que lo use.
- `nearest` devuelve una copia (`std::optional<Node>`), válida aunque otro hilo borre la entrada.
- `read_stream` arma un árbol temporal sin mutex compartido y lo intercambia al final con `swap` (que toma ambos mutex con `std::scoped_lock`).
- La demo `TestRTreeRace` inserta 10 000 rectángulos desde 5 hilos, y después inserta 2000 más mientras 2 hilos buscan ventanas y vecinos sin parar; al final verifica el tamaño y `validate()`.

## 11. Costos

| Operación | Costo típico | Peor caso |
|---|---|---|
| `insert` | `O(log n)` | `O(log n)` más una división `O(capacity^2)` por nivel |
| `search` (ventana pequeña) | `O(log n + k)` | `O(n)`: los rectángulos se solapan |
| `nearest` | `O(log n)` | `O(n)` |
| `remove` | `O(log n)` más las reinserciones | `O(n)` si la búsqueda por solapamiento recorre muchas ramas |
| `validate`, `write_vtk` | `O(n)` | |

# Traits y aliases retirados: BPlusTree, Graph y RTree

Se quitaron de `containers/core/traits.h` y `containers/aliases.h`. Para restaurarlos, pegar cada bloque en su lugar original.

## Concepts (`core/traits.h`, después de `NothrowMovable`)

```cpp
/** Rasgos válidos para BPlusTree: orden >= 3, página, índice y comparador. */
template <typename Traits>
concept BPlusTreeTraitsConcept = BidirectionalContainerTraits<Traits> && OrderedTraits<Traits> && requires {
    typename Traits::ref_type;
    typename Traits::Index;
    typename Traits::Page;
    requires Traits::order >= 3;
};

/** Rasgos válidos para Graph: vértice, peso, nodo y almacenamiento de vértices y aristas. */
template <typename Traits>
concept GraphTraitsConcept = requires {
    typename Traits::vertex_type;
    typename Traits::weight_type;
    typename Traits::Vertices;
    typename Traits::Edges;
    typename Traits::Index;
    requires std::is_arithmetic_v<typename Traits::weight_type>;
};

/** Rasgos válidos para RTree: tipo de coordenada, valor, rectángulo y máximo de entradas por nodo (al menos 4). */
template <typename Traits>
concept RTreeTraitsConcept = requires {
    typename Traits::value_type;
    typename Traits::ref_type;
    typename Traits::coord_type;
    typename Traits::Node;
    typename Traits::Index;
    requires std::is_arithmetic_v<typename Traits::coord_type>;
    requires Traits::order >= 4;
};
```

## BPlusTreeTraits (`core/traits.h`, después de `BTreeTraits`)

```cpp
template <typename Traits> class BPlusNode;
template <typename Node, Bool Reverse> class BPlusIterator;

/**
 * Tipos que configuran un árbol B+: todas las claves viven en las hojas, que están enlazadas entre sí.
 * @tparam T Tipo de la clave.
 * @tparam Comparator Criterio de orden.
 * @tparam Order Máximo de claves por nodo; al menos 3.
 * @tparam R Tipo de la referencia guardada junto a cada clave.
 */
template <typename T, typename Comparator = std::less<T>, std::size_t Order = 4, typename R = Ref>
    requires ComparatorFor<Comparator, T> && (Order >= 3)
struct BPlusTreeTraits {
    using value_type = T;
    using ref_type = R;
    using Compare = Comparator;
    using Node = GeneralNode<T, R>;
    using Index = std::ptrdiff_t;
    using Page = BPlusNode<BPlusTreeTraits>;
    using ForwardIterator = BPlusIterator<Page, false>;
    using BackwardIterator = BPlusIterator<Page, true>;
    using ConstForwardIterator = BPlusIterator<const Page, false>;
    using ConstBackwardIterator = BPlusIterator<const Page, true>;
    static constexpr Index order = Order;
};

```

## GraphTraits y RTreeTraits (`core/traits.h`, al final, antes de `#endif`)

```cpp
template <typename Coord> struct Rect;
template <typename Traits> class RTreeNode;

/**
 * Tipos que configuran un Graph: vértices con posición, aristas con peso y un índice clave -> vértice.
 * @tparam V Tipo de la clave que identifica a un vértice.
 * @tparam W Tipo numérico del peso de las aristas.
 * @tparam Comparator Criterio de orden de las claves, que usa el índice.
 */
template <typename V, typename W = Real, typename Comparator = std::less<V>>
    requires ComparatorFor<Comparator, V> && std::is_arithmetic_v<W>
struct GraphTraits {
    using vertex_type = V;
    using weight_type = W;
    using Compare = Comparator;
    using Index = std::ptrdiff_t;
    /** Vértice: su clave, su posición en el espacio y la primera y última arista que salen de él. */
    struct Vertex {
        V key{};
        Real x = 0, y = 0, z = 0;
        Index head = -1, tail = -1;
    };
    /** Arista dirigida; las que salen de un mismo vértice forman una lista enlazada por `next`. */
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

/**
 * Tipos que configuran un RTree de rectángulos en el plano.
 * @tparam Coordinate Tipo numérico de las coordenadas.
 * @tparam Order Máximo de entradas por nodo; al menos 4.
 * @tparam R Tipo de la referencia guardada junto a cada rectángulo.
 */
template <typename Coordinate = Real, std::size_t Order = 4, typename R = Ref>
    requires std::is_arithmetic_v<Coordinate> && (Order >= 4)
struct RTreeTraits {
    using coord_type = Coordinate;
    using value_type = Rect<Coordinate>;
    using ref_type = R;
    using Node = GeneralNode<value_type, R>;
    using Index = std::ptrdiff_t;
    using Page = RTreeNode<RTreeTraits>;
    template <typename U> using Sequence = Vector<VectorTraits<U>>;
    static constexpr Index order = Order;
};
```

## Includes (`aliases.h`)

```cpp
#include "trees/BPlusTree.h"
#include "trees/RTree.h"
#include "graphs/Graph.h"
```

## Aliases (`aliases.h`, después de `BTreeOf`)

```cpp
/** Árbol B+ ordenado según @p Compare, con nodos de @p Order claves. */
template <typename T, typename Compare = std::less<T>, std::size_t Order = 4>
using BPlusTreeOf = BPlusTree<BPlusTreeTraits<T, Compare, Order>>;

/** Grafo ponderado con vértices identificados por claves de tipo @p V y pesos de tipo @p W. */
template <typename V, typename W = Real, typename Compare = std::less<V>>
using GraphOf = Graph<GraphTraits<V, W, Compare>>;

/** Árbol R de rectángulos con coordenadas de tipo @p Coordinate y nodos de @p Order entradas. */
template <typename Coordinate = Real, std::size_t Order = 4>
using RTreeOf = RTree<RTreeTraits<Coordinate, Order>>;
```

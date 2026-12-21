# `HashTable` sobre un AVL (`containers/hashing/hashtable.h`)

Este documento explica cómo está hecha la `HashTable`: qué guarda, cómo se apoya en el `AVLTree` (ver `02_avl_binarytree_iteradores.md`), qué métodos expone y cómo la prueba `Demos.cpp`.

---

## 1. La idea

Es lo mismo que `std::map`: un diccionario `clave → valor` **ordenado por la clave**. La diferencia está en el árbol que usa por dentro:

| | `std::map` | Esta `HashTable` |
|---|---|---|
| Árbol interno | Rojo-Negro | **AVL** |
| Cómo decide dónde va una clave | `std::less<Key>` (`<`) | `<` sobre la clave |
| Función hash | no | **no** |
| Buscar / insertar / borrar | O(log n) | O(log n) |
| Recorrido | ordenado por clave | ordenado por clave |

Se llama `HashTable` porque así lo pide el curso, pero **no hay función hash ni cubetas**: las claves se **comparan** con `<`.

---

## 2. Cómo guarda clave y valor

Cada nodo del AVL es un `GeneralNode<value_type, ref_type>`, es decir un par `(valor, ref)`. La tabla aprovecha los dos campos:

| Campo del nodo | Qué guarda la `HashTable` | Quién lo usa para comparar |
|---|---|---|
| `value` | la **clave** | sí, el árbol ordena y busca con `<` sobre este campo |
| `ref` | el **valor** | no |

Por eso el tipo del árbol es simplemente:

```cpp
using Tree = AVLTree<AVLTraits<Key, std::less<Key>, Value>>;
```

El tercer parámetro de `AVLTraits` (`R`) es el tipo de `ref`. Ya no existe `MapEntry` ni herencia: la tabla **contiene** un árbol (`Tree m_tree`) y delega.

```cpp
template <typename Key, typename Value> class HashTable {
    Tree m_tree;
public:
    HashTable() = default;
    HashTable(std::initializer_list<std::pair<Key, Value>> values);   // {{k,v},...}
    const_iterator begin() const; const_iterator end() const;
    const_reverse_iterator rbegin() const; const_reverse_iterator rend() const;
    Value& operator[](const Key& key) { return m_tree[key]; }
    bool insert(const Key& key, const Value& value) { return m_tree.insert_unique(key, value).second; }
    template <typename Self> auto find(this Self& self, const Key& key) { return self.m_tree.find_ref(key); }
    bool contains(const Key& key) const { return m_tree.contains(key); }
    bool remove(const Key& key) { return m_tree.remove(key); }
    bool empty() const; std::size_t size() const; void clear();
    auto PreOrder() const;
    void print_tree(std::ostream&, visual::Layout = visual::Layout::Vertical) const;
    friend operator<<, operator>>   // delegan en m_tree
};
```

### 2.1 Qué métodos del árbol se usan

Son los métodos de `BinaryTree` que trabajan **por valor + ref**:

| Método de la tabla | Método del árbol | Detalle |
|---|---|---|
| `operator[](key)` | `BinaryTree::operator[]` | Inserta `ref_type{}` si la clave no existe (`internal_insert(..., unique=true)`) y devuelve `ref()` por referencia |
| `insert(key, value)` | `insert_unique` | `true` si la clave era nueva; **no** sobrescribe |
| `find(key)` | `find_ref` | `Value*` (o `const Value*` en tablas `const`), `nullptr` si no está. Usa *deducing this* para servir a ambos casos con una función |
| `contains`, `remove` | `contains`, `remove` | `remove` rebalancea solo (`after_remove` del AVL) |
| `size`, `empty`, `clear` | los de `BinaryTreeBase` | ver §3 |

Como la tabla no hereda del árbol, ya **no** hay ocultamiento de nombres ni se puede llamar `Parent::remove(Entry(...))`: solo existe la interfaz por clave.

---

## 3. Qué cambió en `BinaryTree` y cómo afecta a la tabla

`BinaryTree` se partió en dos clases (ver `06_merkle_tree.md`, §4.5):

| Clase | Contiene |
|---|---|
| `BinaryTreeBase<Traits, Ops>` | `m_root`, copia profunda, destructor, `clear()`, `empty()`, `height()`, `View`/`tree_view()`, `begin/end/rbegin/rend` y los 6 recorridos. `size()` es virtual puro |
| `BinaryTree<Traits, Ops>` : `BinaryTreeBase` | `m_size`, `Compare`, `insert`, `insert_unique`, `remove`, `find`, `find_ref`, `contains`, `operator[]`, `swap`, ganchos `after_insert`/`after_remove` |

Para `AVLTree` (y por lo tanto para `HashTable`) no cambia nada visible: sigue heredando de `BinaryTree`. Lo que sí cambia es **dónde viven** estas funciones:

| Funcionalidad | De dónde viene ahora |
|---|---|
| Balanceo automático | `AVLTree` (`after_insert` / `after_remove`) |
| `size()` | `BinaryTree` (devuelve `m_size`, override del puro de la base) |
| `empty()`, `height()`, `clear()` | `BinaryTreeBase` (`clear()` llama a `reset()`, que `BinaryTree` extiende para poner `m_size = 0`) |
| Copia profunda y destructor | `BinaryTreeBase` |
| `begin/end`, `InOrder()`, `PreOrder()`... | `BinaryTreeBase` |
| `View` para `print_tree` / `visualize` | `BinaryTreeBase::View` (la etiqueta sale de `print_node`, virtual; el AVL la sobreescribe para agregar `[balance]`) |
| `operator<<` / `operator>>` | `PrintableOp` / `ReadableOp` (vía `SearchTraversalOps`) |
| Mutex | `LockableOp` |

Además `BinaryTreeNode` ganó `is_leaf()`, que ahora comparten `MerkleNode` y cualquier otro nodo binario.

### 3.1 Constructor con lista de inicialización

```cpp
HashTable<std::string, int> edades = {{"ana", 20}, {"eva", 31}, {"luis", 25}};
```

Inserta cada par con `insert_unique`: si la lista repite una clave, **gana la primera** (no sobrescribe, igual que `insert`). El constructor por defecto se declara explícitamente (`= default`) porque, al existir otro constructor, el compilador dejaría de generarlo.

### 3.2 Iteradores (`begin/end/rbegin/rend`)

La tabla ya se puede recorrer con `for` de rango, en **orden de clave** (ascendente con `begin/end`, descendente con `rbegin/rend`):

```cpp
for (const auto& [clave, valor] : edades)
    std::cout << clave << " -> " << valor << '\n';

for (auto it = edades.rbegin(); it != edades.rend(); ++it)
    std::cout << it->first << '\n';          // de mayor a menor
```

Detalles de `basic_const_iterator<TreeIterator>`:

| Aspecto | Cómo es |
|---|---|
| Qué envuelve | un `Tree::ForwardIterator` (`begin/end`) o `Tree::BackwardIterator` (`rbegin/rend`); la misma plantilla sirve para los dos |
| Qué devuelve `*it` | un `std::pair<const Key&, const Value&>` **por valor**, armado con `getValue()` (clave) y `getRef()` (valor) del nodo. No se copia nada: son referencias al nodo |
| `it->first` / `it->second` | `operator->` devuelve un `arrow_proxy` que guarda el par temporal, porque no existe un `pair` real dentro del nodo al que apuntar |
| Categoría | `forward_iterator_tag`: `++it`, `it++`, `==` (el `!=` sale solo en C++20) |
| Solo lectura | `begin()/end()` son `const` y la clave/valor son `const&`: **no se puede modificar** el valor iterando. Para cambiarlo se usa `tabla[clave]` o `find` |

Así la tabla se comporta como un `std::map` ocultando que la clave está en `value` y el valor en `ref` del nodo (§2).

---

## 4. `<<` y `>>`

La tabla delega en el árbol. El formato es el del contenedor genérico: `[(clave,valor),...]`, en orden de clave.

```
[(ana,21),(eva,31),(luis,25)]
```

Al leer, el árbol inserta cada par, así que el texto puede venir **desordenado** (`[(zoe,40),(beto,18),(ana,22)]`) y la tabla queda ordenada. Una lectura inválida (`[(7,70),broken]`) se rechaza sin modificar la tabla.

---

## 5. Visualización

```
      (beto,18)[0]
     ┌──────┴──────┐
(ana,22)[0]   (zoe,40)[0]
```

Es `BinaryTreeBase::View`; `AVLTree::print_node` agrega el `[balance]`. Ver `01_visualizacion.md`.

### 5.1 Paso a paso: `./main hash-steps`

`DemoHashTableStepByStep` inserta 8 nombres con `tabla[clave] = edad` y luego borra `"eva"`, `"rosa"` y `"ana"`. Reutiliza la misma función `AVLStep` que `avl-steps`: recibe la tabla y una lambda con el cambio, así que el mismo código muestra el árbol sin balancear, el caso de rotación y el árbol rebalanceado para el AVL y para la tabla.

```cpp
AVLStep(table, title, [&](auto& t, auto& s) {
    s.insert_unique(key, 0);   // s: copia sin balancear (Unbalanced<Tree>)
    t[key] = age;              // t: la tabla real
});
```

`Unbalanced<Tree>` solo necesita `Tree::value_type`, `Compare`, `ref_type` y `PreOrder()`, y la tabla expone justo eso.

---

## 6. Requisitos de `Key` y `Value`

| Requisito | Por qué |
|---|---|
| `Key` debe tener `operator<` | Es lo único que usa el árbol para ordenar |
| `Value` debe poder construirse por defecto | Para `operator[]` (`ref_type{}`) y para leer con `>>` |
| `Key` y `Value` deben poder escribirse y leerse con `<<` y `>>` | Serialización y dibujo |

Para otro orden (de mayor a menor) habría que pasar otro comparador en `AVLTraits`, igual que `std::map<Key, T, std::greater<Key>>`.

---

## 7. Concurrencia

`insert`, `find`, `contains` y `remove` bloquean el mutex del árbol mientras trabajan. Pero `operator[]` y `find` **devuelven una referencia o un puntero al valor**, y lo que se haga con ellos ocurre **después** de liberar el mutex:

```cpp
tabla[k] += 1;   // la búsqueda/inserción está protegida; el += 1 no
```

Dos hilos que hagan `tabla[k] += 1` sobre la misma clave pueden perder incrementos. La estructura del árbol sí está protegida.

---

## 8. El demo (`./main hash`)

`DemoHashTable` hace dos cosas:

1. **Pruebas propias de la tabla**, con el verificador genérico `Check(ok, "HashTable", mensaje)` (el mismo que usa el demo de Merkle): `operator[]` crea y sobrescribe, `+=` sobre la referencia, `find`/`contains`/`remove`, `>>` desordenado y `<<` ordenado, y `TestInvalidRead` (la misma prueba de lectura inválida que usan los demás contenedores).
2. **Reutiliza los tests de árbol** sobre el árbol interno:

```cpp
TestTree<HashTable<TX, Ref>::Tree>("HashTable (AVL interno)");
```

Como `HashTable::Tree` es un `AVLTree` normal, `TestTree` le aplica sin cambios la visualización en tres layouts, los 6 recorridos, `remove` con verificación de orden (`CheckTree`), persistencia y altura con 1..15 insertados en orden. No hay un `TestHashTable` que repita nada de eso.

```cpp
HashTable<std::string, int> edades = {{"ana", 10}, {"luis", 25}};
edades["ana"] = 20;
edades["eva"] += 1;                         // crea con 0 y suma
if (auto edad = edades.find("luis")) *edad += 5;
edades.remove("nadie");
for (const auto& [k, v] : edades) std::cout << k << '=' << v << ' ';
std::cout << edades << '\n';                // [(ana,20),(eva,1),...]
edades.print_tree(std::cout);
```

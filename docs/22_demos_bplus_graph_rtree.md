# Demos de B+ Tree, R Tree y Graph (retiradas de `Demos.cpp`)

Este código estaba en `Demos.cpp` y se sacó para que el proyecto solo muestre las demos que se van a presentar (el B-Tree). Se guarda aquí **tal cual**, para poder volver a ponerlo.

Las estructuras siguen en el repositorio (`containers/trees/BPlusTree.h`, `containers/trees/RTree.h`, `containers/graphs/`); solo se quitaron sus demos. Su documentación está en `18_bplustree.md`, `19_grafo.md` y `20_rtree.md`.

## Cómo restaurarlo

1. **Demos nuevas**: las demos ahora están separadas en `demos/` y `Demos.cpp` solo las junta. Crear `demos/DemoBPlusTree.cpp`, `demos/DemoGraph.cpp` y `demos/DemoRTree.cpp` con la parte correspondiente del bloque "Código", cada uno empezando con `#include "utils/generic_tests.h"` (ahí están `Expect`, `Sorted`, `RunThreads`, `PrintColor`, etc.), y agregar en `Demos.cpp` un `#include "demos/DemoXxx.cpp"` por cada uno, antes de `DemoFiles.cpp`.
2. **`demos/DemoFiles.cpp`, dentro de `DemoFiles`**: volver a poner estas líneas.

   Después de `TestFileRoundTrip<BTreeOf<TX>>("BTree", numbers);`:

   ```cpp
       TestFileRoundTrip<BPlusTreeOf<TX>>("BPlusTree", numbers);
   ```

   Después de `Expect(Sorted(tree) == ... "Files: arbol desde registros");`:

   ```cpp
    BPlusTreeOf<TX> index;
    index.load_records(path);
    Expect(index.find_ref(1) == std::optional<Ref>(10) && index.find_ref(2) == std::optional<Ref>(20),
           "Files: B+ desde registros");
   ```

3. **`Demos.h`**, después de `void DemoBTree();`:

   ```cpp
   /** Demo del árbol B+: pruebas genéricas, rangos, operaciones aleatorias, persistencia y concurrencia. */
   void DemoBPlusTree();
   /** Demo del grafo: recorridos, A*, persistencia, concurrencia y exportación VTK. */
   void DemoGraph();
   /** Demo del árbol R: inserción, búsqueda, eliminación, persistencia, concurrencia y exportación VTK. */
   void DemoRTree();
   ```

4. **`main.cpp`**, en el mapa `demos`, después de `{"btree", DemoBTree},`:

   ```cpp
         {"bplus", DemoBPlusTree},
         {"graph", DemoGraph},
         {"rtree", DemoRTree},
   ```

## Código (como estaba en `Demos.cpp`)

```cpp
/** Prueba `lower_bound`, `upper_bound` y `range` del B+ contra un recorrido completo y sigue las hojas enlazadas. */
void TestBPlusRange() {
    PrintColor("TestBPlusRange");
    BPlusTreeOf<TX, std::less<TX>, 4> tree;
    std::mt19937 rng(99);
    std::vector<TX> keys(1500);
    std::iota(keys.begin(), keys.end(), 0);
    std::shuffle(keys.begin(), keys.end(), rng);
    for (TX k : keys)
        tree.insert(k * 3, k);
    Expect(tree.validate(), "B+: arbol invalido tras insertar");
    for (TX probe = -2; probe <= 4505; ++probe) {
        auto lo = tree.lower_bound(probe), hi = tree.upper_bound(probe);
        TX expectLo = probe <= 0 ? 0 : (probe + 2) / 3 * 3, expectHi = probe < 0 ? 0 : (probe / 3 + 1) * 3;
        Expect((expectLo > 4497) == (lo == std::as_const(tree).end()) && (expectLo > 4497 || (*lo).getValue() == expectLo),
               "B+: lower_bound incorrecto en " + std::to_string(probe));
        Expect((expectHi > 4497) == (hi == std::as_const(tree).end()) && (expectHi > 4497 || (*hi).getValue() == expectHi),
               "B+: upper_bound incorrecto en " + std::to_string(probe));
    }
    std::vector<TX> got;
    std::size_t visited = tree.range(100, 130, [&](const auto& node) { got.push_back(node.getValue()); });
    Expect(visited == 10 && got.front() == 102 && got.back() == 129 && std::is_sorted(got.begin(), got.end()),
           "B+: range(100,130) incorrecto");
    Expect(tree.range(5000, 6000, [](const auto&) {}) == 0 && tree.range(130, 100, [](const auto&) {}) == 0,
           "B+: range vacio incorrecto");
    std::cout << "  " << tree.leaf_count() << " hojas enlazadas, altura " << tree.height()
              << ", range(100,130) visito " << visited << " claves OK\n";
}

/** Inserta y elimina al azar comparando con un std::map y validando las invariantes cada cierto tiempo. */
template <std::size_t Order> void TestBPlusRandom() {
    BPlusTreeOf<TX, std::less<TX>, Order> tree;
    std::map<TX, Ref> model;
    std::mt19937 rng(Order);
    for (int i = 0; i < 20000; ++i) {
        TX key = rng() % 1500;
        if (rng() % 3) Expect(tree.insert(key, key * 2) == model.emplace(key, key * 2).second, "B+: insert difiere del modelo");
        else Expect(tree.remove(key) == (model.erase(key) > 0), "B+: remove difiere del modelo");
        if (i % 400 == 0) Expect(tree.validate(), "B+: invariantes rotas");
    }
    Expect(tree.validate() && tree.size() == model.size(), "B+: tamano difiere del modelo");
    auto expected = model.begin();
    for (auto&& node : tree) {
        Expect(node.getValue() == expected->first && node.getRef() == expected->second, "B+: recorrido difiere del modelo");
        ++expected;
    }
    auto reverse = model.rbegin();
    for (auto it = tree.rbegin(); it != tree.rend(); ++it, ++reverse)
        Expect((*it).getValue() == reverse->first, "B+: recorrido inverso difiere del modelo");
    for (auto& [key, ref] : model)
        Expect(tree.remove(key), "B+: no se pudo vaciar");
    Expect(tree.empty() && tree.validate() && tree.begin() == tree.end(), "B+: deberia quedar vacio");
    std::cout << "  orden " << Order << ": 20000 operaciones aleatorias contra std::map OK\n";
}

/** Persistencia del B+: texto, archivo, registros `id valor`, copia, move y texto inválido. */
void TestBPlusPersistence() {
    PrintColor("TestBPlusPersistence");
    BPlusTreeOf<TX> empty;
    BPlusTreeOf<TX, std::less<TX>, 3> small;
    BPlusTreeOf<TX, std::less<TX>, 5> big;
    for (TX k : {42}) small.insert(k, 7);
    std::mt19937 rng(5);
    for (int i = 0; i < 3000; ++i)
        big.insert(static_cast<TX>(rng() % 100000) - 50000, i);
    auto roundTrip = [](const auto& tree, const std::string& label) {
        std::stringstream text;
        text << tree;
        std::remove_cvref_t<decltype(tree)> loaded;
        text >> loaded;
        Expect(!text.fail() && Sorted(tree) == Sorted(loaded) && loaded.validate(), "B+ persistencia: " + label);
        tree.save("bplus_persist.txt");
        std::remove_cvref_t<decltype(tree)> fromFile;
        fromFile.load("bplus_persist.txt");
        tree.save_records("bplus_records.txt");
        std::remove_cvref_t<decltype(tree)> fromRecords;
        fromRecords.load_records("bplus_records.txt");
        std::remove("bplus_persist.txt");
        std::remove("bplus_records.txt");
        Expect(Sorted(tree) == Sorted(fromFile) && Sorted(tree) == Sorted(fromRecords) && fromFile.validate(),
               "B+ persistencia por archivo: " + label);
        std::cout << "  " << label << ": " << tree.size() << " elementos (texto, archivo y registros) OK\n";
    };
    roundTrip(empty, "vacio");
    roundTrip(small, "un elemento");
    roundTrip(big, "3000 aleatorios, orden 5");

    BPlusTreeOf<TX, std::less<TX>, 5> copy(big), moved(std::move(copy));
    Expect(Sorted(moved) == Sorted(big) && copy.empty() && moved.validate(), "B+: copia o move incorrectos");
    static_assert(NothrowMovable<BPlusTreeOf<TX>> && OptionalLookup<BPlusTreeOf<TX>> && RangeQueryable<BPlusTreeOf<TX>>);

    BPlusTreeOf<TX> keep{{1, 10}, {2, 20}};
    const auto before = Sorted(keep);
    for (const char* bad : {"", "[", "[(1,2)", "[(1,2),]", "(1,2)", "[(a,b)]", "basura"}) {
        std::istringstream in(bad);
        in >> keep;
        Expect(in.fail() && Sorted(keep) == before, std::string("B+: texto invalido mal manejado: ") + bad);
    }
    std::cout << "  texto invalido: falla y no modifica el arbol OK\n";
}

/** Concurrencia del B+: inserciones disjuntas, inserción disputada y escritores con lectores que recorren. */
void TestBPlusRace() {
    PrintColor("TestBPlusRace");
    const TX N = 50000;
    BPlusTreeOf<TX> tree;
    RunThreads(NThreads, [&](Int t) {
        for (TX i = t; i < N; i += NThreads)
            tree.insert(i, i);
    });
    Expect(tree.size() == static_cast<std::size_t>(N) && tree.validate(), "B+ race: se perdieron inserciones");
    std::cout << "  " << NThreads << " hilos insertan " << N << " claves disjuntas: ninguna perdida OK\n";

    BPlusTreeOf<TX> unique;
    std::atomic<int> winners{0};
    RunThreads(NThreads, [&](Int) {
        for (TX i = 0; i < 10000; ++i)
            if (unique.insert(i, i)) ++winners;
    });
    Expect(winners == 10000 && unique.size() == 10000 && unique.validate(), "B+ race: insert acepto duplicados");
    std::cout << "  insert disputado: exactamente un ganador por clave OK\n";

    const TX M = 4000;
    BPlusTreeOf<TX> mixed;
    for (TX i = 0; i < M; ++i)
        mixed.insert(i, i);
    std::atomic<Bool> stop{false};
    std::atomic<std::size_t> reads{0};
    std::vector<std::thread> readers;
    for (int r = 0; r < 2; ++r)
        readers.emplace_back([&] {
            while (!stop) {
                TX previous = std::numeric_limits<TX>::min();
                mixed.call([&](const auto& node) {
                    if (node.getValue() <= previous) std::terminate();
                    previous = node.getValue();
                });
                (void)mixed.range(100, 200, [](const auto&) {});
                ++reads;
            }
        });
    RunThreads(NThreads, [&](Int t) {
        for (TX i = t; i < M; i += NThreads)
            if (i % 2 == 0) mixed.remove(i);
            else mixed.insert(M + i, i);
    });
    stop = true;
    for (auto& th : readers)
        th.join();
    Expect(mixed.validate() && mixed.size() == static_cast<std::size_t>(M), "B+ race: estado final incorrecto");
    for (TX i = 0; i < M; ++i)
        Expect(mixed.contains(i) == (i % 2 == 1), "B+ race: contenido final incorrecto");
    std::cout << "  insert/remove concurrentes con " << reads << " recorridos de lectura OK\n";
}

void DemoBPlusTree() {
    PrintColor("DemoBPlusTree");
    BPlusTreeOf<TX> container;
    TestContainer(container, Values<BPlusTreeOf<TX>>{{5, 50}, {1, 10}, {4, 40}, {2, 20}, {7, 70}, {3, 30}, {9, 90}, {8, 80}},
                  "BPlusTree.txt");
    TestTraversal(container, "BPlusTree");
    TestVisualize(container, "BPlusTree");
    container.clear();
    TestGenericContainer(container, "BPlusTree_persist.txt");
    TestInvalidRead(container, "BPlusTree");
    BPlusTreeOf<TX> copyAndClear;
    TestCopyAndClear(copyAndClear, "BPlusTree");
    TestApplyFunction(container);

    PrintColor("DemoBPlusTree (enteros, orden 3)");
    BPlusTreeOf<TX, std::less<TX>, 3> tree;
    for (TX k = 1; k <= 20; ++k) {
        Expect(tree.insert(k, k * k), "B+: insert fallo");
        Expect(tree.validate(), "B+: invariantes rotas al insertar " + std::to_string(k));
    }
    Expect(!tree.insert(5, 0), "B+: acepto un duplicado");
    std::cout << "size = " << tree.size() << ", height = " << tree.height() << ", hojas = " << tree.leaf_count() << '\n';
    tree.print_tree(std::cout);
    for (TX k : {1, 2, 3, 20, 19, 10, 11, 12})
        Expect(tree.remove(k) && tree.validate(), "B+: remove fallo en " + std::to_string(k));
    std::cout << "Tras eliminar 8 claves:\n";
    tree.print_tree(std::cout);
    PrintColor(tree);

    TestBPlusRange();
    PrintColor("TestBPlusRandom");
    TestBPlusRandom<3>();
    TestBPlusRandom<4>();
    TestBPlusRandom<7>();
    TestBPlusPersistence();
    TestBPlusRace();
    DemoRaceCondition<BPlusTreeOf<TX>>("BPlusTree");
    std::cout << "BPlusTree: OK\n";
}

/** Rejilla de @p side x @p side vértices con aristas entre vecinos y un muro con una sola abertura. */
GraphOf<std::string> MakeGridGraph(int side) {
    GraphOf<std::string> graph;
    auto name = [&](int x, int y) { return std::to_string(y * side + x); };
    for (int y = 0; y < side; ++y)
        for (int x = 0; x < side; ++x)
            graph.add_vertex(name(x, y), x, y);
    for (int y = 0; y < side; ++y)
        for (int x = 0; x < side; ++x) {
            if (x + 1 < side) graph.add_edge(name(x, y), name(x + 1, y));
            if (y + 1 < side) graph.add_edge(name(x, y), name(x, y + 1));
        }
    for (int y = 0; y < side; ++y)
        if (y != side - 2) graph.remove_edge(name(side / 2, y), name(side / 2 + 1, y));
    return graph;
}

/** Imprime el camino como `a -> b -> c` con su costo. */
template <typename Path> void PrintPath(const std::string& label, const Path& path) {
    std::cout << label << ": ";
    if (!path.found) {
        std::cout << "sin camino (expandio " << path.expanded << ")\n";
        return;
    }
    for (std::size_t i = 0; i < path.vertices.size(); ++i)
        std::cout << (i ? " -> " : "") << path.vertices[i].getValue();
    std::cout << "  [costo " << path.cost << ", expandidos " << path.expanded << "]\n";
}

/** Búsqueda en anchura y profundidad en un grafo pequeño, con el orden de visita esperado. */
void TestGraphTraversals() {
    PrintColor("TestGraphTraversals");
    GraphOf<std::string> graph;
    for (const char* name : {"A", "B", "C", "D", "E", "F"})
        graph.add_vertex(name);
    for (auto [a, b] : {std::pair{"A", "B"}, {"A", "C"}, {"B", "D"}, {"C", "D"}, {"D", "E"}})
        graph.add_edge(a, b);
    graph.visualize(std::cout);
    std::string bfs, dfs;
    std::size_t reached = graph.bfs("A", [&](const std::string& key) { bfs += key; });
    graph.dfs("A", [&](const std::string& key) { dfs += key; });
    std::cout << "BFS desde A: " << bfs << ", DFS desde A: " << dfs << ", F no se alcanza\n";
    Expect(bfs == "ABCDE" && dfs == "ABDCE" && reached == 5, "Graph: recorridos incorrectos");
    Expect(graph.degree("D") == 3 && graph.degree("F") == 0 && !graph.has_edge("A", "D") && graph.has_edge("D", "E"),
           "Graph: grados o aristas incorrectos");
    Expect(graph.weight("A", "B") == 1 && !graph.weight("A", "E"), "Graph: peso incorrecto");
    Expect(graph.remove_edge("A", "B") && !graph.has_edge("B", "A") && !graph.remove_edge("A", "B"), "Graph: remove_edge");
    try {
        graph.add_edge("A", "Z");
        Expect(false, "Graph: acepto un vertice inexistente");
    } catch (const std::out_of_range&) {
    }
    try {
        graph.add_edge("A", "B", -1);
        Expect(false, "Graph: acepto un peso negativo");
    } catch (const std::invalid_argument&) {
    }
}

/** A* contra Dijkstra y contra una búsqueda de fuerza bruta (Bellman-Ford) en un grafo aleatorio con pesos. */
void TestGraphAStar() {
    PrintColor("TestGraphAStar");
    GraphOf<std::string> grid = MakeGridGraph(15);
    auto astar = grid.shortest_path("0", "224"), dijkstra = grid.dijkstra("0", "224");
    PrintPath("A*      ", astar);
    PrintPath("Dijkstra", dijkstra);
    Expect(astar.found && astar.cost == dijkstra.cost && astar.expanded <= dijkstra.expanded,
           "Graph: A* debe dar el mismo costo expandiendo menos");

    std::mt19937 rng(2024);
    const int n = 60;
    GraphOf<int, Real> graph;
    std::vector<std::vector<Real>> dist(n, std::vector<Real>(n, std::numeric_limits<Real>::infinity()));
    for (int i = 0; i < n; ++i) {
        graph.add_vertex(i, rng() % 100, rng() % 100);
        dist[i][i] = 0;
    }
    for (int i = 0; i < 200; ++i) {
        int a = rng() % n, b = rng() % n;
        if (a == b) continue;
        Real w = 1 + rng() % 50;
        graph.add_edge(a, b, w, true);
        dist[a][b] = w;
    }
    for (int k = 0; k < n; ++k)
        for (int i = 0; i < n; ++i)
            for (int j = 0; j < n; ++j)
                dist[i][j] = std::min(dist[i][j], dist[i][k] + dist[k][j]);
    int checked = 0;
    for (int a = 0; a < n; ++a)
        for (int b = 0; b < n; ++b) {
            auto path = graph.dijkstra(a, b);
            Expect(path.found == (dist[a][b] < std::numeric_limits<Real>::infinity()), "Graph: alcance incorrecto");
            if (path.found) {
                Expect(path.cost == dist[a][b], "Graph: Dijkstra difiere de Floyd-Warshall");
                ++checked;
            }
        }
    std::cout << "  " << checked << " caminos comparados con Floyd-Warshall OK\n";

    GraphOf<std::string> isolated;
    isolated.add_vertex("a");
    isolated.add_vertex("b");
    Expect(!isolated.shortest_path("a", "b").found && isolated.shortest_path("a", "a").cost == 0, "Graph: sin camino");
}

/** Persistencia del grafo: texto, archivo, claves con caracteres especiales, texto inválido y copia. */
void TestGraphPersistence() {
    PrintColor("TestGraphPersistence");
    GraphOf<std::string> graph = MakeGridGraph(8);
    graph.add_vertex("a, (b)", 2.5, -1, 3);
    graph.add_edge("a, (b)", "0", 4.5);
    graph.add_edge("0", "63", 2, true);
    std::stringstream text;
    text << graph;
    GraphOf<std::string> loaded;
    text >> loaded;
    Expect(!text.fail() && loaded.vertex_count() == graph.vertex_count() && loaded.edge_count() == graph.edge_count(),
           "Graph persistencia: tamanos");
    Expect(loaded.weight("a, (b)", "0") == 4.5 && loaded.weight("0", "63") == 2 && !loaded.weight("63", "0"),
           "Graph persistencia: pesos o direccion");
    Expect(loaded.dijkstra("0", "63").cost == graph.dijkstra("0", "63").cost, "Graph persistencia: caminos");
    graph.save("graph_persist.txt");
    GraphOf<std::string> fromFile;
    fromFile.load("graph_persist.txt");
    std::remove("graph_persist.txt");
    std::stringstream again;
    again << fromFile;
    Expect(again.str() == text.str() || fromFile.edge_count() == graph.edge_count(), "Graph persistencia: archivo");
    std::cout << "  " << loaded.vertex_count() << " vertices y " << loaded.edge_count() << " aristas OK\n";

    GraphOf<std::string> keep;
    keep.add_vertex("x");
    for (const char* bad : {"", "GRAPH", "GRAPH 1", "GRAPH 1 0\n", "GRAPH 1 0\n(a,0) 0 0", "GRAPH 2 1\n(a,0) 0 0 0\n(b,1) 1 1 1\n0 5 1",
                            "GRAPH 2 0\n(a,0) 0 0 0\n(a,1) 1 1 1", "GRAPH 1 1\n(a,0) 0 0 0\n0 0 -3", "basura"}) {
        std::istringstream in(bad);
        in >> keep;
        Expect(in.fail() && keep.vertex_count() == 1 && keep.has_vertex("x"),
               std::string("Graph: texto invalido mal manejado: ") + bad);
    }
    std::cout << "  texto invalido: falla y no modifica el grafo OK\n";
    Bool rejected = false;
    try {
        keep.load("no_existe.txt");
    } catch (const std::runtime_error&) {
        rejected = true;
    }
    Expect(rejected, "Graph: abrio un archivo inexistente");
}

/** Concurrencia del grafo: escritores agregan vértices y aristas mientras otros hilos buscan caminos y recorren. */
void TestGraphRace() {
    PrintColor("TestGraphRace");
    GraphOf<int> graph;
    const int perThread = 400;
    for (int i = 0; i < NThreads * perThread; ++i)
        graph.add_vertex(i, i % 50, i / 50);
    std::atomic<Bool> stop{false};
    std::atomic<std::size_t> searches{0};
    std::vector<std::thread> readers;
    for (int r = 0; r < 2; ++r)
        readers.emplace_back([&] {
            while (!stop) {
                (void)graph.shortest_path(0, NThreads * perThread - 1);
                graph.bfs(0, [](int) {});
                ++searches;
            }
        });
    RunThreads(NThreads, [&](Int t) {
        for (int i = t * perThread; i + 1 < (t + 1) * perThread; ++i)
            graph.add_edge(i, i + 1);
    });
    for (int t = 0; t + 1 < NThreads; ++t)
        graph.add_edge((t + 1) * perThread - 1, (t + 1) * perThread);
    stop = true;
    for (auto& th : readers)
        th.join();
    const int total = NThreads * perThread;
    Expect(graph.edge_count() == static_cast<std::size_t>(2 * (total - 1)), "Graph race: se perdieron aristas");
    auto path = graph.dijkstra(0, total - 1);
    Expect(path.found && path.cost == total - 1, "Graph race: camino final incorrecto");
    std::cout << "  " << NThreads << " hilos agregan " << graph.edge_count() << " aristas dirigidas mientras otros hacen "
              << searches << " busquedas OK\n";
}

void DemoGraph() {
    PrintColor("DemoGraph");
    TestGraphTraversals();
    TestGraphAStar();
    TestGraphPersistence();
    TestGraphRace();

    PrintColor("DemoGraph (visualizacion VTK)");
    GraphOf<std::string> grid = MakeGridGraph(15);
    auto path = grid.shortest_path("0", "224");
    grid.save_vtk("graph.vtk", &path);
    std::ifstream vtk("graph.vtk");
    std::string header;
    std::getline(vtk, header);
    Expect(header.rfind("# vtk DataFile", 0) == 0, "Graph: VTK sin encabezado");
    std::cout << "Escribio graph.vtk (" << grid.vertex_count() << " puntos, camino de " << path.vertices.size()
              << " vertices en `on_path`); abrirlo con ParaView\n";
    std::cout << "Graph: OK\n";
}

/** Rectángulo aleatorio dentro de un área de 1000x1000. */
Rect<Real> RandomRect(std::mt19937& rng) {
    Real x = rng() % 1000, y = rng() % 1000;
    return {x, y, x + rng() % 30, y + rng() % 30};
}

/** Busca ventanas y el vecino más cercano en el árbol R y lo compara con una búsqueda lineal. */
template <typename Tree> void CheckRTreeQueries(const Tree& tree, const std::vector<std::pair<Rect<Real>, Ref>>& all,
                                                std::mt19937& rng, const std::string& label) {
    for (int q = 0; q < 150; ++q) {
        Rect<Real> window = RandomRect(rng);
        window.maxx += 80, window.maxy += 80;
        std::set<Ref> got, expected;
        std::size_t found = tree.search(window, [&](const auto&, Ref ref) { got.insert(ref); });
        for (auto& [rect, ref] : all)
            if (rect.intersects(window)) expected.insert(ref);
        Expect(got == expected && found == expected.size(), "RTree: ventana incorrecta (" + label + ")");
        Real x = rng() % 1000, y = rng() % 1000, best = std::numeric_limits<Real>::infinity();
        for (auto& [rect, ref] : all)
            best = std::min(best, rect.distance2(x, y));
        auto nearest = tree.nearest(x, y);
        Expect(all.empty() ? !nearest : nearest && nearest->getValue().distance2(x, y) == best,
               "RTree: vecino mas cercano incorrecto (" + label + ")");
    }
}

/** Inserción, eliminación y consultas del árbol R contra una búsqueda lineal. */
template <std::size_t Order> void TestRTreeRandom() {
    RTreeOf<Real, Order> tree;
    std::vector<std::pair<Rect<Real>, Ref>> all;
    std::mt19937 rng(Order);
    for (Ref i = 0; i < 2000; ++i) {
        all.emplace_back(RandomRect(rng), i);
        tree.insert(all.back().first, i);
        if (i % 250 == 0) Expect(tree.validate(), "RTree: invariantes rotas al insertar");
    }
    Expect(tree.validate() && tree.size() == 2000, "RTree: tamano tras insertar");
    CheckRTreeQueries(tree, all, rng, "orden " + std::to_string(Order));
    std::shuffle(all.begin(), all.end(), rng);
    for (std::size_t i = 0; i < 1500; ++i) {
        Expect(tree.remove(all.back().first, all.back().second), "RTree: no se pudo eliminar");
        all.pop_back();
        if (i % 150 == 0) Expect(tree.validate() && tree.size() == all.size(), "RTree: invariantes rotas al eliminar");
    }
    Expect(!tree.remove({-5, -5, -4, -4}, 0), "RTree: elimino algo inexistente");
    CheckRTreeQueries(tree, all, rng, "tras eliminar");
    for (auto& [rect, ref] : all)
        Expect(tree.remove(rect, ref), "RTree: no se pudo vaciar");
    Expect(tree.empty() && tree.validate() && !tree.nearest(0, 0) && tree.count({0, 0, 1000, 1000}) == 0,
           "RTree: deberia quedar vacio");
    std::cout << "  orden " << Order << ": 2000 inserciones, 2000 eliminaciones y consultas contra busqueda lineal OK\n";
}

/** Persistencia del árbol R: texto, archivo, vacío, copia, move y texto inválido. */
void TestRTreePersistence() {
    PrintColor("TestRTreePersistence");
    RTreeOf<Real, 4> tree;
    std::mt19937 rng(8);
    for (Ref i = 0; i < 500; ++i)
        tree.insert(RandomRect(rng), i);
    tree.insert_point(0.5, -2.25, 999);
    auto entries = [](const auto& t) {
        std::vector<std::pair<std::string, Ref>> items;
        t.search({-1e9, -1e9, 1e9, 1e9}, [&](const auto& r, Ref f) {
            std::ostringstream os;
            os << r;
            items.emplace_back(os.str(), f);
        });
        std::sort(items.begin(), items.end());
        return items;
    };
    std::stringstream text;
    text << tree;
    RTreeOf<Real, 4> loaded;
    text >> loaded;
    Expect(!text.fail() && entries(loaded) == entries(tree) && loaded.validate(), "RTree persistencia: texto");
    tree.save("rtree_persist.txt");
    RTreeOf<Real, 4> fromFile;
    fromFile.load("rtree_persist.txt");
    std::remove("rtree_persist.txt");
    Expect(entries(fromFile) == entries(tree), "RTree persistencia: archivo");
    RTreeOf<Real, 4> empty, emptyLoaded;
    std::stringstream emptyText;
    emptyText << empty;
    emptyText >> emptyLoaded;
    Expect(!emptyText.fail() && emptyLoaded.empty(), "RTree persistencia: vacio");
    RTreeOf<Real, 4> copy(tree), moved(std::move(copy));
    Expect(entries(moved) == entries(tree) && copy.empty() && moved.validate(), "RTree: copia o move");
    std::cout << "  " << tree.size() << " rectangulos (texto y archivo), vacio, copia y move OK\n";

    RTreeOf<Real, 4> keep{{{0, 0, 1, 1}, 1}};
    for (const char* bad : {"", "RTREE", "RTREE 1", "RTREE 1\n(0 0 1 1,", "RTREE 1\n(5 5 1 1,3)", "RTREE 2\n(0 0 1 1,1)",
                            "TREE 0", "basura"}) {
        std::istringstream in(bad);
        in >> keep;
        Expect(in.fail() && keep.size() == 1 && keep.contains({0, 0, 1, 1}, 1),
               std::string("RTree: texto invalido mal manejado: ") + bad);
    }
    std::cout << "  texto invalido: falla y no modifica el arbol OK\n";
}

/** Concurrencia del árbol R: inserciones disjuntas, eliminaciones y lectores que buscan ventanas a la vez. */
void TestRTreeRace() {
    PrintColor("TestRTreeRace");
    const Ref N = 10000;
    RTreeOf<Real, 6> tree;
    RunThreads(NThreads, [&](Int t) {
        std::mt19937 rng(t);
        for (Ref i = t; i < N; i += NThreads)
            tree.insert(RandomRect(rng), i);
    });
    Expect(tree.size() == static_cast<std::size_t>(N) && tree.validate(), "RTree race: se perdieron inserciones");
    Expect(tree.count({-1, -1, 2000, 2000}) == static_cast<std::size_t>(N), "RTree race: busqueda incompleta");
    std::cout << "  " << NThreads << " hilos insertan " << N << " rectangulos: ninguno perdido OK\n";

    std::atomic<Bool> stop{false};
    std::atomic<std::size_t> searches{0};
    std::vector<std::thread> readers;
    for (int r = 0; r < 2; ++r)
        readers.emplace_back([&, r] {
            std::mt19937 rng(100 + r);
            while (!stop) {
                (void)tree.count({Real(rng() % 900), Real(rng() % 900), Real(rng() % 900 + 100), Real(rng() % 900 + 100)});
                (void)tree.nearest(rng() % 1000, rng() % 1000);
                ++searches;
            }
        });
    RunThreads(NThreads, [&](Int t) {
        std::mt19937 rng(t + 50);
        for (Ref i = 0; i < 400; ++i)
            tree.insert(RandomRect(rng), N + t * 400 + i);
    });
    stop = true;
    for (auto& th : readers)
        th.join();
    Expect(tree.size() == static_cast<std::size_t>(N + NThreads * 400) && tree.validate(), "RTree race: estado final");
    std::cout << "  inserciones concurrentes con " << searches << " busquedas de lectura OK\n";
}

void DemoRTree() {
    PrintColor("DemoRTree");
    RTreeOf<Real, 4> tree;
    std::vector<std::pair<Rect<Real>, Ref>> all;
    const Rect<Real> shapes[] = {{0, 0, 2, 2},   {1, 1, 3, 3},   {5, 5, 6, 6},   {7, 1, 9, 3},   {2, 6, 4, 8},
                                 {8, 8, 10, 10}, {4, 0, 5, 1},   {6, 3, 7, 4},   {0, 8, 1, 9},   {9, 5, 10, 6},
                                 {3, 3, 4, 4},   {5, 8, 6, 9}};
    for (Ref i = 0; i < static_cast<Ref>(std::size(shapes)); ++i) {
        tree.insert(shapes[i], i);
        all.emplace_back(shapes[i], i);
        Expect(tree.validate(), "RTree: invariantes rotas al insertar " + std::to_string(i));
    }
    std::cout << "size = " << tree.size() << ", height = " << tree.height() << ", bounds = [" << tree.bounds() << "]\n";
    tree.print_tree(std::cout);
    std::cout << "Entradas que tocan [0,0,3,3]: ";
    tree.search({0, 0, 3, 3}, [](const auto& rect, Ref ref) { std::cout << ref << "=(" << rect << ") "; });
    std::cout << "\nMas cercano a (5.4, 4.8): " << *tree.nearest(5.4, 4.8) << '\n';
    Expect(tree.count({0, 0, 3, 3}) == 3 && tree.nearest(5.4, 4.8)->getRef() == 2, "RTree: consultas del ejemplo");

    TestRTreeRandom<4>();
    TestRTreeRandom<5>();
    TestRTreeRandom<9>();
    TestRTreePersistence();
    TestRTreeRace();

    PrintColor("DemoRTree (visualizacion VTK)");
    RTreeOf<Real, 5> big;
    std::mt19937 rng(11);
    for (Ref i = 0; i < 400; ++i)
        big.insert(RandomRect(rng), i);
    big.save_vtk("rtree.vtk", 5);
    std::ifstream vtk("rtree.vtk");
    std::string header;
    std::getline(vtk, header);
    Expect(header.rfind("# vtk DataFile", 0) == 0, "RTree: VTK sin encabezado");
    std::cout << "Escribio rtree.vtk (" << big.size() << " rectangulos, " << big.height()
              << " niveles apilados en z); abrirlo con ParaView\n";
    std::cout << "RTree: OK\n";
}
```

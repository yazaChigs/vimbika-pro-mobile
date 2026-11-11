import 'package:vimbika_pro/model/sale_status.dart';
import 'package:vimbika_pro/services/isar_service.dart';

import '../services/printer_service.dart';
import 'package:vimbika_pro/app_constants/app_theme.dart';
import 'package:vimbika_pro/sales/sale_receipt_screen.dart';
import 'package:vimbika_pro/model/branch.dart';
import 'package:vimbika_pro/model/customer.dart';
import 'package:vimbika_pro/model/mobile_pos_shift.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../app_constants/app_constants.dart';
import '../model/sale.dart';
import 'package:intl/intl.dart';
import '../services/excel_export_service.dart';
import '../services/sale_service.dart'; // Import SaleService
import '../services/mobile_shift_service.dart'; // Import MobileShiftService
import 'imported_sales_preview_screen.dart'; // Import the new preview screen
import '../model/user.dart'; // Import User model
import 'package:vimbika_pro/model/branch_stock.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  List<Sale> _allSales = [];
  List<Sale> _filteredSales = [];
  
  List<Branch> _branches = [];
  List<Customer> _customers = [];
  
  String _searchQuery = '';
  Branch? _selectedBranch;
  Customer? _selectedCustomer;
  String _selectedStatus = SaleStatus.COMPLETE.toString(); // All, Fully Paid, Partially Paid
  bool _currentShiftOnly = false;
  
  bool _isLoading = true;
  MobilePosShift? _currentShift;
  String? _loggedInUserId; 
  String? _loggedInUserName; // Added to store the logged-in user's username

  DateTime? _filterStartDate;
  bool _isOnline = false; // Added for offline/online mode
  DateTime? _filterEndDate;

  final DateTime _apiStartDate = DateTime.now().subtract(const Duration(days: 7)).copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0);
  final DateTime _apiEndDate = DateTime.now().copyWith(hour: 23, minute: 59, second: 59, millisecond: 999, microsecond: 999);

  final SaleService _saleService = SaleService(); // Initialize SaleService
  final IsarService _isarService = IsarService();
  final ExcelExportService _excelExportService = ExcelExportService();
  final MobilePosShiftService _mobileShiftService = MobilePosShiftService(); // Initialize MobilePosShiftService

  Map<String, double> get _totalRevenueByCurrency {
    final Map<String, double> revenueByCurrency = {};
    for (var sale in _filteredSales) {
      if ((sale.saleStatus != SaleStatus.REVERSED.toString() && sale.saleStatus != SaleStatus.CREDIT_NOTE.toString()) && sale.currency.value != null) {
        final currencySymbol = sale.currency.value!.symbol ?? 'N/A';
        revenueByCurrency[currencySymbol] = (revenueByCurrency[currencySymbol] ?? 0) + sale.grandTotal;
      }
    }
    return revenueByCurrency;
  }

  @override
  void initState() {
    super.initState();
    _filterStartDate = DateTime.now().copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0);
    _filterEndDate = DateTime.now().copyWith(hour: 23, minute: 59, second: 59, millisecond: 999, microsecond: 999);
    
    _loadLocalData().then((_) {
      if (mounted) {
        _syncOnlineSales();
      }
    });
  }

  void _sortSales(List<Sale> sales) {
    sales.sort((a, b) {
      final bool aSynced = a.isSynced;
      final bool bSynced = b.isSynced;
      
      if (aSynced != bSynced) {
        return aSynced ? 1 : -1;
      }
      
      return (b.timeIniated ?? "").compareTo(a.timeIniated ?? "");
    });
  }

  Future<void> _loadLocalData() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
      });
    }

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    
    _currentShift = await _getCurrentShift();

    // Load logged-in user ID and username
    final bool isOfflineMode = prefs.getBool(AppConstants.keyIsOfflineMode) ?? false;
    final String userKey = isOfflineMode ? AppConstants.keyOfflineUserData : AppConstants.keyOnlineUserData;
    final String? userJson = prefs.getString(userKey);
    if (userJson != null) {
      try {
        final Map<String, dynamic> userMap = jsonDecode(userJson);
        final User loggedInUser = User.fromJson(userMap);
        _loggedInUserId = loggedInUser.id;
        
        _loggedInUserName = loggedInUser.userName;
      } catch (e) {
        // ignore: avoid_print
        debugPrint('Error decoding user data: $e');
      }
    }

    // Load Branches
    final List<String> branchJson = prefs.getStringList('branches') ?? [];
    final List<Branch> loadedBranches = branchJson.map((e) => Branch.fromJson(jsonDecode(e))).toList();

    
    // Initialize selected branch from default branch
    final String defaultBranchKey = isOfflineMode ? AppConstants.keyOfflineBranch : AppConstants.keyDefaultBranch;
    final String? defaultBranchJson = prefs.getString(defaultBranchKey);
    Branch? initialSelectedBranch;
    
    if (defaultBranchJson != null) {
      try {
        final Branch defaultBranch = Branch.fromJson(jsonDecode(defaultBranchJson));
        // Find matching branch from loaded branches to ensure reference is correct
        initialSelectedBranch = loadedBranches.cast<Branch?>().firstWhere(
          (b) => b?.id == defaultBranch.id, 
          orElse: () => null
        );
      } catch (e) {
        // Ignored, fallback to null
      }
    }

    // Load Customers
    final String customerKey = isOfflineMode ? AppConstants.keyOfflineCustomers : AppConstants.keyCustomers;
    final List<String> customerJson = prefs.getStringList(customerKey) ?? [];
    final List<Customer> loadedCustomers = customerJson.map((e) => Customer.fromJson(jsonDecode(e))).toList();

    const String backupSalesKey = 'backup_sales';

    // Load local sales from Isar
    final List<Sale> localSales = await _saleService.getAllSales();
    
    // Load backup sales from SharedPreferences
    final List<String> backupSalesJson = prefs.getStringList(backupSalesKey) ?? [];
    final List<Sale> backupSales = backupSalesJson.map((e) => Sale.fromJson(jsonDecode(e))).toList();

    final Map<String, Sale> combinedSalesMap = {};

    for (var sale in localSales) {
      final String key = sale.posReference ?? sale.id.toString();
      combinedSalesMap[key] = sale;
    }
    
    for (var sale in backupSales) {
      final String key = sale.posReference ?? sale.id.toString();
      if (!combinedSalesMap.containsKey(key)) {
        combinedSalesMap[key] = sale;
      }
    }

    List<Sale> combinedSales = combinedSalesMap.values.toList();
    _sortSales(combinedSales);

    if (mounted) {
      setState(() {
        _branches = loadedBranches;
        _selectedBranch ??= initialSelectedBranch;
        _customers = loadedCustomers;
        _allSales = combinedSales;
        _isLoading = false;
        _applyFilters();
      });
    } else {
      _branches = loadedBranches;
      _selectedBranch ??= initialSelectedBranch;
      _customers = loadedCustomers;
      _allSales = combinedSales;
      _isLoading = false;
    }
  }

  Future<void> _syncOnlineSales() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final bool isOfflineMode = prefs.getBool(AppConstants.keyIsOfflineMode) ?? false;
    if (isOfflineMode) return;

    try {
      final List<Sale> fetchedOnlineSales = await _saleService.fetchSales(
        startDate: _apiStartDate,
        endDate: _apiEndDate,
        branchId: _selectedBranch?.id,
        userId: _loggedInUserId, // Pass logged-in user ID
      );
      List<Sale> onlineSales = fetchedOnlineSales.map((s) => Sale.fromJson(s.toJson())).toList();

      final Map<String, Sale> salesMap = { for (var s in _allSales) (s.posReference ?? s.id.toString()): s };

      for (var sale in onlineSales) {
        final String key = sale.posReference ?? sale.id.toString();
        salesMap[key] = sale;
      }

      List<Sale> combinedSales = salesMap.values.toList();
      _sortSales(combinedSales);

      // Save combined sales to backup to avoid re-fetching
      await prefs.setStringList('backup_sales', combinedSales.map((s) => jsonEncode(s.toJson())).toList());

      if (mounted) {
        setState(() {
          _allSales = combinedSales;
          _applyFilters();
        });
      } else {
        _allSales = combinedSales;
      }
    } catch (e) {
      if (mounted) {
        debugPrint('Error syncing online sales: $e');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to sync online sales: $e')),
        );
      }
    }
  }

  Future<void> _syncUnsyncedSales() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
      });
    }
    try {
      await _saleService.syncSales();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unsynced sales synced successfully'), backgroundColor: Colors.green),
        );
      }
      await _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to sync sales: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<MobilePosShift?> _getCurrentShift() async {
    final prefs = await SharedPreferences.getInstance();
    final currentShiftJson = prefs.getString(AppConstants.keyCurrentOpenShift);
    if (currentShiftJson != null) {
      return MobilePosShift.fromRawJson(currentShiftJson);
    }
    return null;
  }

  Future<void> _loadData() async {
    await _loadLocalData();
    if(mounted){
      await _syncOnlineSales();
    }
  }

  void _applyFilters() {
    if (mounted) {
      setState(() {
        _filteredSales = _allSales.where((sale) {
          // 1. Search Filter (Customer Name or Sale ID)
          final matchesSearch = (sale.customer.value?.name.toLowerCase().contains(_searchQuery.toLowerCase()) ?? false) ||
                               (sale.referenceNumber?.contains(_searchQuery.toLowerCase()) ?? false) ||
                               (_searchQuery.isEmpty);

          // 2. Branch Filter
          final matchesBranch = _selectedBranch == null || sale.branch.value?.id == _selectedBranch!.id;

          // 3. Customer Filter
          final matchesCustomer = _selectedCustomer == null || sale.customer.value?.id == _selectedCustomer!.id;

          // 4. Status Filter
          final matchesStatus = _selectedStatus == 'All' || sale.saleStatus == _selectedStatus;

          // 5. Shift Filter
          bool matchesShift = true;
          if (_currentShiftOnly && _currentShift != null) {
             matchesShift = sale.shiftReference == _currentShift?.shiftReference;
          }
          
          // 6. Date Filter
          bool matchesDate = true;
          if (_filterStartDate != null && _filterEndDate != null) {
              try {
                  DateTime saleDate;
                  try {
                    saleDate = DateTime.parse(sale.timeIniated!);
                  } catch (e) {
                    // Try parsing with the custom format if ISO fails
                    saleDate = DateFormat(AppConstants.APP_DATE_TIME_FMT).parse(sale.timeIniated!);
                  }
                  matchesDate = saleDate.isAfter(_filterStartDate!) && saleDate.isBefore(_filterEndDate!);
              } catch (e) {
                  matchesDate = false;
              }
          }

          // 8. User Filter (by createdByName matching loggedInUserName)
          bool matchesCreatedByName = _loggedInUserName == null || (sale.createdByName != null && sale.createdByName == _loggedInUserName);

          if (sale.isSynced != true && sale.createdByName == null) {
            matchesCreatedByName = true;
          }

          return matchesSearch && matchesBranch && matchesCustomer && matchesStatus && matchesShift && matchesDate
              && matchesCreatedByName;
        }).toList();
      });
    }
  }
  
  String _formatDate(String dateString) {
    try {
      DateTime date;
      try {
        date = DateTime.parse(dateString);
      } catch (e) {
        date = DateFormat(AppConstants.APP_DATE_TIME_FMT).parse(dateString);
      }
      return DateFormat('MMM dd, yyyy').format(date);
    } catch (e) {
      return dateString; // fallback
    }
  }

  Future<void> _reverseSale(Sale sale) async {
    // 1. Check if the sale is already reversed
    if (sale.saleStatus == SaleStatus.REVERSED.toString() || sale.saleStatus == SaleStatus.CREDIT_NOTE.toString()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This sale has already been reversed.'), backgroundColor: Colors.orange),
        );
      }
      return;
    }

    final TextEditingController notesController = TextEditingController();
    final GlobalKey<FormState> formKey = GlobalKey<FormState>();

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reverse Sale?'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Are you sure you want to reverse this sale? This action cannot be undone.'),
              const SizedBox(height: 16),
              TextFormField(
                controller: notesController,
                decoration: const InputDecoration(
                  labelText: 'Notes *',
                  hintText: 'Enter reason/notes for reversing...',
                  border: OutlineInputBorder(),
                ),
                maxLines: 3,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Notes are required for reversal';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('Reverse', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) {
      notesController.dispose();
      return;
    }

    final String reversalNotes = notesController.text.trim();
    notesController.dispose();

    if (mounted) {
      setState(() {
        _isLoading = true;
      });
    }
    try {
      // Update sale status and save to Isar
      final reversedSale = sale.copyWith(
        saleStatus: SaleStatus.REVERSED.toString(),
        notes: reversalNotes.isNotEmpty ? reversalNotes : sale.notes,
      );
      await _saleService.saveSale(reversedSale);

      // Revert stock quantities in Isar
      final branchStocks = await _isarService.getAllBranchStocks();
      for (final item in sale.allItems) {
        final stockIndex = branchStocks.indexWhere((bs) => bs.item.value?.id == item.inventoryItem.value?.id);
        if (stockIndex != -1) {
          final currentStock = branchStocks[stockIndex];
          final updatedStock = currentStock.copyWith(stock: currentStock.stock + item.quantity);
          branchStocks[stockIndex] = updatedStock;
        }
      }
      await _isarService.saveBranchStocks(branchStocks);

      // Revert stock quantities in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      _isOnline = !(prefs.getBool(AppConstants.keyIsOfflineMode) ?? false);
      final String branchStockKey = _isOnline ? AppConstants.keyBranchStock : AppConstants.keyOfflineBranchStock;
      
      // Load branch stock from SharedPreferences
      final List<String> currentBranchStockJson = prefs.getStringList(branchStockKey) ?? [];
      List<BranchStock> branchStocksFromPrefs = currentBranchStockJson.map((e) => BranchStock.fromJson(jsonDecode(e))).toList();

      for (final item in sale.allItems) {
        final stockIndex = branchStocksFromPrefs.indexWhere((bs) => bs.item.value?.id == item.inventoryItem.value?.id);
        if (stockIndex != -1) {
          final currentStock = branchStocksFromPrefs[stockIndex];
          final updatedStock = currentStock.copyWith(stock: currentStock.stock + item.quantity);
          branchStocksFromPrefs[stockIndex] = updatedStock;
        }
      }

      final List<String> updatedBranchStockJson = branchStocksFromPrefs.map((bs) => jsonEncode(bs.toJson())).toList();
      await prefs.setStringList(branchStockKey, updatedBranchStockJson);


      // Run to API if synced and id is not null (which means it comes from API usually)
      if (sale.isSynced == true && sale.id != null) {
        await _saleService.reverseSale(sale.id.toString(), notes: reversedSale.notes);
      }

      // Record the reversal activity in the current shift
      if (_currentShift != null) {
        await _mobileShiftService.recordSaleReversalActivity(reversedSale, _currentShift!);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Warning: No active shift found to record reversal activity.'), backgroundColor: Colors.orange),
          );
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sale reversed successfully'), backgroundColor: Colors.green),
        );
      }
      await _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to reverse sale: $e'), backgroundColor: Colors.red),
        );
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _selectDateRange(BuildContext context) async {
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _filterStartDate != null && _filterEndDate != null 
          ? DateTimeRange(start: _filterStartDate!, end: _filterEndDate!)
          : null,
    );
    if (picked != null) {
      if (mounted) {
        setState(() {
          _filterStartDate = picked.start.copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0);
          _filterEndDate = picked.end.copyWith(hour: 23, minute: 59, second: 59, millisecond: 999, microsecond: 999);
        });
      }
      _applyFilters();
    }
  }

  Future<void> _exportSales() async {
    if (_filteredSales.isEmpty) {
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No sales to export.'), backgroundColor: Colors.orange),
        );
      }
      return;
    }

    if (mounted) setState(() => _isLoading = true);
    try {
      final String fileName = 'Sales_Export_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}';
      await _excelExportService.exportSalesToExcel(_filteredSales, fileName);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sales exported as $fileName.xlsx'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to export sales: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _exportAllSalesToExcel() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final allSales = await _saleService.getAllSales();
      if (allSales.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No sales to export.'), backgroundColor: Colors.orange),
          );
        }
        return;
      }
      await _excelExportService.exportSalesToExcel(allSales, 'isarsales');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All sales exported to isarsales.xlsx'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to export all sales: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _importSales() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final result = await _excelExportService.importSalesFromExcel();
      if (result.isNotEmpty && result['sales'] != null) {
        final List<Sale> importedSales = List<Sale>.from(result['sales']);
        final String? filePath = result['filePath'];

        if(mounted){
          final List<Sale>? selectedSales = await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => ImportedSalesPreviewScreen(
                importedSales: importedSales,
                excelFilePath: filePath,
              ),
            ),
          );

          if (selectedSales != null && selectedSales.isNotEmpty) {
            final SharedPreferences prefs = await SharedPreferences.getInstance();
            const String backupSalesKey = 'backup_sales';
            
            final List<String> existingBackupJson = prefs.getStringList(backupSalesKey) ?? [];
            final Map<String, Sale> backupSalesMap = {
                for (var s in existingBackupJson.map((e) => Sale.fromJson(jsonDecode(e)))) 
                    (s.posReference ?? s.id.toString()): s
            };

            for (var sale in selectedSales) {
                final String key = sale.posReference ?? sale.id.toString();
                backupSalesMap[key] = sale;
            }

            final List<String> combinedBackupJson = backupSalesMap.values.map((s) => jsonEncode(s.toJson())).toList();
            await prefs.setStringList(backupSalesKey, combinedBackupJson);

            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('${selectedSales.length} sales imported successfully!'), backgroundColor: Colors.green),
              );
            }
            await _loadData();
          } else {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('No sales were selected for import.'), backgroundColor: Colors.orange),
              );
            }
          }
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No sales found in the selected file.'), backgroundColor: Colors.orange),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to import sales: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.nearlyWhite,
      appBar: AppBar(
        title: const Text('Sales History', style: AppTheme.title),
        backgroundColor: AppTheme.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: AppTheme.nearlyBlack),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (_isLoading) return;
              switch (value) {
                case 'sync':
                  _syncUnsyncedSales();
                  break;
                case 'export':
                  _exportSales();
                  break;
                case 'export_all_isar':
                  _exportAllSalesToExcel();
                  break;
                case 'import':
                  _importSales();
                  break;
                case 'refresh':
                  _loadData();
                  break;
              }
            },
            itemBuilder: (BuildContext context) => [
              PopupMenuItem<String>(
                value: 'sync',
                enabled: !_isLoading,
                child: const ListTile(
                  leading: Icon(Icons.sync),
                  title: Text('Sync Unsynced Sales'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ),
              PopupMenuItem<String>(
                value: 'export',
                enabled: !_isLoading,
                child: const ListTile(
                  leading: Icon(Icons.file_download_outlined),
                  title: Text('Export Sales to Excel'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ),
              PopupMenuItem<String>(
                value: 'export_all_isar',
                enabled: !_isLoading,
                child: const ListTile(
                  leading: Icon(Icons.download_for_offline_outlined),
                  title: Text('Export All Sales to Isar Excel'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ),
              PopupMenuItem<String>(
                value: 'import',
                enabled: !_isLoading,
                child: const ListTile(
                  leading: Icon(Icons.file_upload_outlined),
                  title: Text('Import Sales from Excel'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ),
              PopupMenuItem<String>(
                value: 'refresh',
                enabled: !_isLoading,
                child: const ListTile(
                  leading: Icon(Icons.refresh),
                  title: Text('Refresh Sales'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ),
            ],
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                _buildSearchAndFilters(),
                Container(
                  width: double.infinity,
                  color: AppTheme.vimbikaBlue.withAlpha(20),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(
                              children: [
                                const TextSpan(text: 'Total Sales: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                TextSpan(text: '${_filteredSales.length}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.vimbikaBlue)),
                              ],
                            ),
                          ),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                const Text('Total Revenue:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                const SizedBox(height: 4),
                                if (_totalRevenueByCurrency.isEmpty)
                                  const Text('0.00', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.vimbikaBlue)),
                                ..._totalRevenueByCurrency.entries.map((entry) => Padding(
                                  padding: const EdgeInsets.only(top: 2.0),
                                  child: Text(
                                    '${entry.key} ${entry.value.toStringAsFixed(2)}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.vimbikaBlue),
                                    textAlign: TextAlign.right,
                                  ),
                                )),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _filteredSales.isEmpty
                      ? _buildEmptyState()
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: _filteredSales.length,
                          itemBuilder: (context, index) {
                            final sale = _filteredSales[index];
                            final String currentDate = _formatDate(sale.timeIniated ?? '');
                            final bool showDivider = index == 0 || _formatDate(_filteredSales[index - 1].timeIniated ?? '') != currentDate;

                            Widget saleCard = Card(
                              margin: const EdgeInsets.only(bottom: 12),
                              elevation: 1,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              color: (sale.saleStatus == SaleStatus.REVERSED.toString() || sale.saleStatus == SaleStatus.CREDIT_NOTE.toString()) ? Colors.red.withOpacity(0.1) : AppTheme.white, // Added this line
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(builder: (context) => SaleReceiptScreen(sale: sale)),
                                  );
                                },
                                onLongPress: () => _reverseSale(sale),
                                child: Padding(
                                  padding: const EdgeInsets.all(12.0),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: AppTheme.vimbikaBlue.withAlpha(25),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: const Icon(Icons.receipt_long, color: AppTheme.vimbikaBlue, size: 20),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  sale.customer.value?.name ?? 'Walk-in Customer',
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '${DateFormat(AppConstants.APP_DATE_TIME_FMT).format(DateTime.parse(sale.timeIniated!))} • ${sale.allItems.length} items',
                                                  style: const TextStyle(fontSize: 12, color: AppTheme.grey),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                '${sale.currency.value?.symbol ?? ''}${sale.grandTotal.toStringAsFixed(2)}',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                  color: (sale.saleStatus == SaleStatus.REVERSED.toString() || sale.saleStatus == SaleStatus.CREDIT_NOTE.toString()) ? Colors.grey : AppTheme.vimbikaBlue,
                                                  decoration: (sale.saleStatus == SaleStatus.REVERSED.toString() || sale.saleStatus == SaleStatus.CREDIT_NOTE.toString()) ? TextDecoration.lineThrough : null,
                                                ),
                                              ),
                                              if (sale.referenceNumber != null && sale.referenceNumber!.isNotEmpty)
                                                Text('#${sale.referenceNumber}',
                                                    style: const TextStyle(fontSize: 11, color: AppTheme.grey)),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const Padding(
                                        padding: EdgeInsets.symmetric(vertical: 8.0),
                                        child: Divider(height: 1, thickness: 0.5),
                                      ),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: (sale.saleStatus == SaleStatus.REVERSED.toString() || sale.saleStatus == SaleStatus.CREDIT_NOTE.toString())
                                                        ? Colors.grey.withAlpha(30)
                                                        : ((sale.saleStatus == SaleStatus.COMPLETE.toString() || sale.saleStatus == SaleStatus.PENDING.toString())
                                                            ? Colors.green.withAlpha(30)
                                                            : Colors.orange.withAlpha(30)),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    sale.saleStatus ?? 'COMPLETE',
                                                    style: TextStyle(
                                                      color: (sale.saleStatus == SaleStatus.REVERSED.toString() || sale.saleStatus == SaleStatus.CREDIT_NOTE.toString())
                                                          ? Colors.grey
                                                          : ((sale.saleStatus == SaleStatus.COMPLETE.toString() || sale.saleStatus == SaleStatus.PENDING.toString())
                                                              ? Colors.green
                                                                : Colors.orange),
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                                if (sale.isSynced == false)
                                                  const Padding(
                                                    padding: EdgeInsets.only(left: 8.0),
                                                    child: Icon(Icons.cloud_off, size: 14, color: Colors.red),
                                                  ),
                                                if (sale.isSynced == true)
                                                  const Padding(
                                                    padding: EdgeInsets.only(left: 8.0),
                                                    child: Icon(Icons.check_circle, size: 14, color: Colors.green),
                                                  ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    'Branch: ${sale.branch.value?.name ?? 'Main'}',
                                                    style: const TextStyle(fontSize: 11, color: AppTheme.grey),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (sale.saleStatus != SaleStatus.REVERSED.toString() && sale.saleStatus != SaleStatus.CREDIT_NOTE.toString())
                                            IconButton(
                                              constraints: const BoxConstraints(),
                                              padding: EdgeInsets.zero,
                                              icon: const Icon(Icons.print, color: AppTheme.vimbikaBlue, size: 20),
                                              onPressed: () async {
                                                final printerService = PrinterService();
                                                try {
                                                  await printerService.init();
                                                  if (printerService.isConnected) {
                                                    await printerService.printSale(sale);
                                                    if (mounted) {
                                                      ScaffoldMessenger.of(context).showSnackBar(
                                                        const SnackBar(content: Text('Printing receipt...')),
                                                      );
                                                    }
                                                  } else {
                                                    if (mounted) {
                                                      ScaffoldMessenger.of(context).showSnackBar(
                                                        const SnackBar(
                                                          content: Text('No printer connected. Please check settings.'),
                                                          backgroundColor: Colors.orange,
                                                        ),
                                                      );
                                                    }
                                                  }
                                                } catch (e) {
                                                  if (mounted) {
                                                    ScaffoldMessenger.of(context).showSnackBar(
                                                      SnackBar(
                                                        content: Text('Failed to print: $e'),
                                                        backgroundColor: Colors.red,
                                                      ),
                                                    );
                                                  }
                                                }
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );

                            if (showDivider) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 8.0),
                                    child: Text(
                                      currentDate,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.grey),
                                    ),
                                  ),
                                  saleCard,
                                ],
                              );
                            }
                            return saleCard;
                          },
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildSearchAndFilters() {
    return Container(
      color: AppTheme.white,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          TextField(
            onChanged: (val) {
              _searchQuery = val;
              _applyFilters();
            },
            decoration: InputDecoration(
              hintText: 'Search by customer or receipt ID...',
              prefixIcon: const Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              filled: true,
              fillColor: AppTheme.nearlyWhite,
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => _selectDateRange(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: _filterStartDate == null ? AppTheme.nearlyWhite : AppTheme.vimbikaBlue.withAlpha(25),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: _filterStartDate == null ? Colors.grey.withAlpha(50) : AppTheme.vimbikaBlue),
                    ),
                    child: Row(
                      children: [
                        Text(
                          _filterStartDate == null 
                            ? 'Date Range' 
                            : '${DateFormat('MMM dd').format(_filterStartDate!)} - ${DateFormat('MMM dd').format(_filterEndDate!)}', 
                          style: TextStyle(fontSize: 12, fontWeight: _filterStartDate == null ? FontWeight.normal : FontWeight.bold)
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.calendar_today, size: 14),
                      ],
                    ),
                  ),
                ),
                if (_filterStartDate != null)
                   IconButton(
                       icon: const Icon(Icons.close, size: 16),
                       padding: EdgeInsets.zero,
                       constraints: const BoxConstraints(),
                       onPressed: () {
                           if (mounted) {
                             setState(() {
                                 _filterStartDate = DateTime.now().copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0);
                                 _filterEndDate = DateTime.now().copyWith(hour: 23, minute: 59, second: 59, millisecond: 999, microsecond: 999);
                             });
                           }
                           _applyFilters();
                       }
                   ),
                const SizedBox(width: 8),
                _buildFilterChip('Status', [SaleStatus.COMPLETE.toString(), SaleStatus.PENDING.toString(), SaleStatus.REVERSED.toString(), SaleStatus.CREDIT_NOTE.toString()], _selectedStatus, (val) {
                  if (mounted) setState(() => _selectedStatus = val);
                  _applyFilters();
                }),
                const SizedBox(width: 8),
                _buildCompactDropdown<Branch>('Branch', _branches, _selectedBranch, (val) {
                  if (mounted) setState(() => _selectedBranch = val);
                  _applyFilters();
                }, (b) => b.name ?? ''),
                const SizedBox(width: 8),
                _buildCompactDropdown<Customer>('Customer', _customers, _selectedCustomer, (val) {
                  if (mounted) setState(() => _selectedCustomer = val);
                  _applyFilters();
                }, (c) => c.name ?? ''),
                if (_currentShift != null) ...[
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Current Shift', style: TextStyle(fontSize: 12)),
                    selected: _currentShiftOnly,
                    onSelected: (bool selected) {
                      if (mounted) {
                        setState(() {
                          _currentShiftOnly = selected;
                        });
                      }
                      _applyFilters();
                    },
                    selectedColor: AppTheme.vimbikaBlue.withAlpha(25),
                    checkmarkColor: AppTheme.vimbikaBlue,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, List<String> options, String selectedValue, Function(String) onSelected) {
    return PopupMenuButton<String>(
      onSelected: onSelected,
      itemBuilder: (context) => [
        const PopupMenuItem(value: 'All', child: Text('All')), // Added 'All' option
        ...options.map((opt) => PopupMenuItem(value: opt, child: Text(opt))),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selectedValue == 'All' ? AppTheme.nearlyWhite : AppTheme.vimbikaBlue.withAlpha(25),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selectedValue == 'All' ? Colors.grey.withAlpha(50) : AppTheme.vimbikaBlue),
        ),
        child: Row(
          children: [
            Text('$label: ${selectedValue == 'All' ? 'All' : selectedValue}', style: TextStyle(fontSize: 12, fontWeight: selectedValue == 'All' ? FontWeight.normal : FontWeight.bold)),
            const Icon(Icons.arrow_drop_down, size: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactDropdown<T>(String label, List<T> items, T? selectedValue, ValueChanged<T?> onChanged, String Function(T) itemLabel) {
    return PopupMenuButton<T?>(
      onSelected: onChanged,
      itemBuilder: (context) => [
        PopupMenuItem<T?>(value: null, child: Text('All')),
        ...items.map((item) => PopupMenuItem<T?>(value: item, child: Text(itemLabel(item)))),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selectedValue == null ? AppTheme.nearlyWhite : AppTheme.vimbikaBlue.withAlpha(25),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selectedValue == null ? Colors.grey.withAlpha(50) : AppTheme.vimbikaBlue),
        ),
        child: Row(
          children: [
            Text('$label: ${selectedValue == null ? 'All' : itemLabel(selectedValue)}', 
                 style: TextStyle(fontSize: 12, fontWeight: selectedValue == null ? FontWeight.normal : FontWeight.bold)),
            const Icon(Icons.arrow_drop_down, size: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.search_off_rounded, size: 64, color: AppTheme.grey.withAlpha(125)),
          const SizedBox(height: 16),
          const Text('No sales records found.', style: TextStyle(color: AppTheme.grey, fontSize: 18)),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              if (mounted) {
                setState(() {
                  _searchQuery = '';
                  _selectedBranch = null;
                  _selectedCustomer = null;
                  _selectedStatus = 'All'; // Changed to 'All'
                  _currentShiftOnly = false;
                  _filterStartDate = null;
                  _filterEndDate = null;
                });
              }
              _applyFilters();
            },
            child: const Text('Clear all filters'),
          ),
        ],
      ),
    );
  }
}

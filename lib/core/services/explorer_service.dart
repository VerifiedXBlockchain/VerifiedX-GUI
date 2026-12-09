import 'dart:typed_data';

import '../../features/price/models/price_data.dart';
import '../../features/btc_web/models/btc_web_vbtc_token.dart';
import '../../features/btc_web/models/vbtc_compile_data.dart';
import '../../features/btc_web/models/watched_withdrawal.dart';
import '../../features/price/models/price_history_item.dart';
import '../../features/nft/models/web_nft.dart';
import '../../features/token/models/token_vote_topic.dart';
import '../../features/token/models/web_fungible_token.dart';
import '../../features/web/models/web_address.dart';
import '../../utils/json_converters.dart';
import '../../utils/toast.dart';

import '../../features/nft/models/nft.dart';
import '../../features/node/models/masternode.dart';
import '../../features/transactions/models/web_transaction.dart';
import '../../features/web/models/paginated_response.dart';
import '../../features/web/models/web_block.dart';
import '../env.dart';
import 'base_service.dart';
import 'package:dio/dio.dart';
import '../utils/user_error_message.dart';

class ExplorerService extends BaseService {
  /// Vaults the node answered with a FROST preparation: not watched, for good.
  static final Set<String> _vaultsNotWatched = {};

  /// [hostOverride] is for tests; the app always talks to Spyglass.
  ExplorerService({String? hostOverride})
      : super(
          hostOverride: hostOverride ?? Env.explorerApiBaseUrl,
        );

  Future<List<Masternode>> searchValidators(String query) async {
    try {
      final response = await getJson('/masternodes/name/$query/');

      final results = [response];

      final List<Masternode> masternodes = [];
      for (final result in results) {
        masternodes.add(Masternode.fromJson(result));
      }

      return masternodes;
    } catch (e) {
      print(e);
      return [];
    }
  }

  Future<List<BtcWebVbtcToken>> getWebVbtcTokens(String address) async {
    try {
      final response = await getJson('/btc/vbtc-v2/$address/');

      final results = response['results'];
      final List<BtcWebVbtcToken> tokens = [];
      for (final result in results) {
        result['address'] = address;
        tokens.add(BtcWebVbtcToken.fromJson(result));
      }

      return tokens;
    } catch (e) {
      print(e);
      return [];
    }
  }

  Future<BtcWebVbtcToken> getWebVbtcTokenDetail(
      String scIdentifier, String address) async {
    try {
      final response = await getJson('/btc/vbtc-v2/detail/$scIdentifier/');
      response['address'] = address;
      return BtcWebVbtcToken.fromJson(response);
    } catch (e) {
      print(e);
      throw "Error getting token details";
    }
  }

  /// Spyglass answers 404 for an address it has never seen on chain, which is
  /// a genuinely empty address. Any other failure (network, server error,
  /// unparseable payload) is logged and rethrown: an empty default here would
  /// claim a zero balance and, for a Vault, "not deactivated", which is what
  /// hid a recovered Vault's state.
  Future<WebAddress> getWebAddress(String address) async {
    try {
      final data = await getJson('/addresses/$address');
      return WebAddress.fromJson(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return WebAddress(address: address, balance: 0.0);
      }
      print("getWebAddress($address) failed: $e");
      rethrow;
    } catch (e) {
      print("getWebAddress($address) failed: $e");
      rethrow;
    }
  }

  // Future<double> getBalance(String address) async {
  //   try {
  //     final response = await getJson('/addresses/$address');

  //     return response['balance'];
  //   } catch (e) {
  //     // print(e);
  //     return 0.0;
  //   }
  // }

  Future<WebTransaction?> retrieveTransaction(String hash) async {
    try {
      final data = await getJson('/transaction/$hash');
      return WebTransaction.fromJson(data);
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<PriceData?> retrievePriceData(String cointype) async {
    try {
      final result = await getJson('/cmc-price/$cointype');
      if (result.containsKey('success') && result['success'] == true) {
        return PriceData.fromJson(result['data']);
      }
      return null;
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<List<PriceHistoryItem>> listPriceHistory(String cointype) async {
    try {
      final result = await getJson('/cmc-price/$cointype/history/');
      if (result.containsKey('success') && result['success'] == true) {
        final List<dynamic> data = result['data'];

        return data
            .map((e) => PriceHistoryItem(
                DateTime.fromMillisecondsSinceEpoch((e[1] * 1000).round()),
                e[0]))
            .toList();
      }

      print(result[['message']]);
      return [];
    } catch (e) {
      print(e);
      return [];
    }
  }

  Future<PaginatedResponse<WebTransaction>> getTransactions({
    required int page,
    required String address,
    int limit = 10,
  }) async {
    try {
      final params = {
        'page': page,
        'limit': limit,
      };

      final response =
          await getJson('/transaction/address/$address', params: params);

      final List<WebTransaction> results = response['results']
          .map<WebTransaction>((json) => WebTransaction.fromJson(json))
          .toList();
      return PaginatedResponse(
          count: response['count'],
          page: response['page'],
          num_pages: response['num_pages'],
          results: results);
    } catch (e) {
      print("ERRR");
      print(e);
      return PaginatedResponse.empty();
    }
  }

  /// Whether [address] has any transaction on record. Unlike [getTransactions]
  /// it throws when the explorer cannot answer, so a caller can tell an
  /// unused address from a failed lookup.
  Future<bool> addressHasHistory(String address) async {
    final response = await getJson(
      '/transaction/address/$address',
      params: {'page': 1, 'limit': 1},
    );
    final count = response['count'];
    if (count is! int) {
      throw "Unexpected transaction count for $address";
    }
    return count > 0;
  }

  Future<PaginatedResponse<WebTransaction>>
      getTransactionsFromMultipleAddresses({
    required int page,
    required List<String> addresses,
    int limit = 10,
  }) async {
    try {
      final params = {
        'page': page,
        'limit': limit,
      };

      final response = await getJson(
          '/transaction/addresses/${addresses.join(',')}',
          params: params);

      final List<WebTransaction> results = response['results']
          .map<WebTransaction>((json) => WebTransaction.fromJson(json))
          .toList();
      return PaginatedResponse(
          count: response['count'],
          page: response['page'],
          num_pages: response['num_pages'],
          results: results);
    } catch (e) {
      print("ERRR");
      print(e);
      return PaginatedResponse.empty();
    }
  }

  Future<WebBlock?> getLatestBlock() async {
    try {
      final response = await getJson('/blocks', params: {'limit': 1});

      if (response['results'] != null &&
          (response['results'] as List).isNotEmpty) {
        return WebBlock.fromJson(response['results'].first);
      }
      return null;
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<List<Nft>> listNfts(
    String ownerAddress, {
    int page = 1,
    String? search,
  }) async {
    try {
      final params = {
        'owner_address': ownerAddress,
        'page': page,
        'search': search ?? '',
      };

      final response = await getJson('/nft/', params: params);

      // final items = response['results'] as List<dynamic>;

      final List<Nft> results = response['results']
          .map<Nft>((json) => WebNft.fromJson(json).smartContract)
          .toList();
      return results;
      // return items.map((n) => Nft.fromJson(n['data'])).toList();
    } catch (e) {
      print("listNfts Error");
      print(e);
      return [];
    }
  }

  Future<PaginatedResponse<WebNft>> listNftsAsWebNfts(
    String ownerAddress, {
    int page = 1,
    String? search,
  }) async {
    try {
      final params = {
        'owner_address': ownerAddress,
        'page': page,
        'search': search ?? '',
      };

      final response = await getJson('/nft/', params: params);

      // final items = response['results'] as List<dynamic>;

      final List<WebNft> results = response['results']
          .map<WebNft>((json) => WebNft.fromJson(json))
          .toList();
      return PaginatedResponse(
        results: results,
        page: response['page'],
        count: response['count'],
        num_pages: response['num_pages'],
      );
      // return items.map((n) => Nft.fromJson(n['data'])).toList();
    } catch (e) {
      print("listNftsAsWebNfts Error");
      print(e);
      return PaginatedResponse.empty();
    }
  }

  Future<List<Nft>> listNftsFromMultipleOwners(
    List<String?> ownerAddress, {
    int page = 1,
    String? search,
  }) async {
    try {
      final addresses =
          ownerAddress.where((element) => element != null).join(',');

      final params = {
        'page': page,
        'search': search ?? '',
      };

      final response =
          await getJson('/nft/addresses/$addresses', params: params);

      // final items = response['results'] as List<dynamic>;

      final List<Nft> results = response['results']
          .map<Nft>((json) => WebNft.fromJson(json).smartContract)
          .toList();
      return results;
      // return items.map((n) => Nft.fromJson(n['data'])).toList();
    } catch (e) {
      print("listNfts Error");
      print(e);
      return [];
    }
  }

  Future<List<Nft>> listMintedNfts(
    String minterAddress, {
    int page = 1,
    String? search,
  }) async {
    try {
      final params = {
        'minter_address': minterAddress,
        'page': page,
        'search': search ?? '',
      };

      final response = await getJson('/nft/', params: params);

      // final items = response['results'] as List<dynamic>;

      final List<Nft> results = response['results']
          .map<Nft>((json) => WebNft.fromJson(json).smartContract)
          .toList();
      return results;
      // return items.map((n) => Nft.fromJson(n['data'])).toList();
    } catch (e) {
      print(e);
      return [];
    }
  }

  Future<List<String>> listedNftIds(String ownerAddress) async {
    try {
      final response = await getJson('/nft/listed/$ownerAddress/');
      return response['results'].map<String>((id) => id.toString()).toList()
          as List<String>;
    } catch (e) {
      print(e);
      return [];
    }
  }

  Future<Nft?> retrieveNft(String id) async {
    try {
      final response = await getJson('/nft/$id');

      return WebNft.fromJson(response).smartContract;
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<WebNft?> retrieveWebNft(String id) async {
    try {
      final response = await getJson('/nft/$id');

      return WebNft.fromJson(response);
    } catch (e) {
      print(e);
      return null;
    }
  }

  /// The address a VFX name resolves to, or null when Spyglass knows no such
  /// name (HTTP 404, or an answer without an address). Other failures are
  /// rethrown, so a send is never made on a guess. The lookup is
  /// case-sensitive and names are stored lowercase, so [name] is trimmed and
  /// lowercased first.
  Future<String?> resolveAdnr(String name) async {
    final normalized = name.trim().toLowerCase();
    try {
      final data = await getJson('/addresses/adnr/${Uri.encodeComponent(normalized)}');
      final address = data['address'];
      return address is String && address.trim().isNotEmpty ? address.trim() : null;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return null;
      }
      print("resolveAdnr($normalized) failed: $e");
      rethrow;
    }
  }

  Future<bool> adnrAvailable(String adnr) async {
    try {
      await getJson('/addresses/adnr/$adnr');
      return false;
    } catch (e) {
      return true;
    }
  }

  Future<String?> uploadAsset(
      Uint8List bytes, String filename, String? ext) async {
    FormData body = FormData();

    final MultipartFile file =
        MultipartFile.fromBytes(bytes, filename: filename);
    MapEntry<String, MultipartFile> entry = MapEntry("file", file);

    body.files.add(entry);

    final response = await postFormData('/media/', data: body);

    if (!response.containsKey("url")) return null;

    return response['url'];
  }

  Future<int?> validatorCount() async {
    try {
      final response =
          await getJson('/masternodes/', params: {'limit': 0}, inspect: true);

      return response['count'];
    } catch (e) {
      print("Explorer masternodes");
      print(e);
      return null;
    }
  }

  Future<double> faucetInfo() async {
    try {
      final response = await getJson('/faucet/request');
      return response['max_amount'] ?? 0;
    } catch (e) {
      return 0;
    }
  }

  Future<String> faucetRequest(
      String phone, double amount, String address) async {
    final params = {
      'phone': phone,
      'amount': amount,
      'address': address,
    };

    print(params);
    try {
      final response = await postJson(
        '/faucet/request/',
        params: params,
        validateStatus: (status) {
          return status != null && status < 500;
        },
      );

      print(response);
      final data = response['data'];

      if (data['uuid'] != null) {
        return data['uuid'];
      }

      Toast.error(data['message']);
      throw Exception(data['message']);
    } catch (e) {
      Toast.error(userErrorMessage(e));
      throw Exception(e);
    }
  }

  Future<String> faucetVerify(
    String uuid,
    String code,
  ) async {
    try {
      final response = await postJson(
        '/faucet/verify/',
        params: {
          'uuid': uuid,
          'verification_code': code,
        },
        validateStatus: (status) {
          return status != null && status < 500;
        },
      );

      final data = response['data'];

      if (data['hash'] != null) {
        return data['hash'];
      }

      throw Exception(data['message']);
    } catch (e) {
      throw Exception(e);
    }
  }

  Future<List<WebFungibleTokenBalance>> getTokenBalances(String address) async {
    try {
      final response = await getJson("/addresses/${address.trim()}/tokens/");

      final List<dynamic> tokenDataList = response['tokens'];

      final List<WebFungibleTokenBalance> tokenBalances = [];
      for (final tokenData in tokenDataList) {
        final token = WebFungibleToken.fromJson(tokenData['token']);
        final balance = parseJsonDouble(tokenData['balance']);

        tokenBalances.add(WebFungibleTokenBalance(
            address: response['address'], token: token, balance: balance));
      }

      return tokenBalances;
    } catch (e) {
      print("getTokenBalances($address) failed: $e");
      return [];
    }
  }

  Future<WebFungibleTokenDetail?> retrieveToken(String scId) async {
    try {
      final response = await getJson("/fungible-tokens/$scId/");
      if (response.containsKey('token')) {
        return WebFungibleTokenDetail(
          token: WebFungibleToken.fromJson(response['token']),
          holders: response.containsKey('holders') ? response['holders'] : [],
        );
      }
      print("retrieveToken error");
      print("could not parse data");
      return null;
    } catch (e) {
      print("retrieveToken error");
      print(e);
      return null;
    }
  }

  Future<PaginatedResponse<WebTokenVoteTopic>> listTokenVotingTopics(
      String scId,
      {int page = 1,
      int limit = 10}) async {
    try {
      final response = await getJson("/fungible-tokens/$scId/voting-topics/");
      final List<WebTokenVoteTopic> results = response['results']
          .map<WebTokenVoteTopic>((json) => WebTokenVoteTopic.fromJson(json))
          .toList();

      return PaginatedResponse(
          count: response['count'],
          page: response['page'],
          num_pages: response['num_pages'],
          results: results);
    } catch (e) {
      print("listTokenVotingTopics error");
      print(e);
      return PaginatedResponse.empty();
    }
  }

  Future<WebTokenVoteTopic?> retrieveTokenVotingTopic(String topicId) async {
    try {
      final result = await getJson("/fungible-tokens/voting-topics/$topicId/");
      return WebTokenVoteTopic.fromJson(result);
    } catch (e) {
      print("retrieveTokenVotingTopic");
      print(e);
      return null;
    }
  }

  Future<String?> btcAdnrLookup(String btcAddress) async {
    try {
      final result = await getJson('/adnr/btc/$btcAddress/');
      return result['domain'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<VbtcCompileData?> vbtcCompileData(String vfxAddress) async {
    try {
      final result = await getJson('/btc/vbtc-compile-data/$vfxAddress/');
      return VbtcCompileData(
        smartContractUID: result['SmartContractUID'],
        depositAddress: result['DepositAddress'],
        publicKeyProofs: result['PublicKeyProofs'],
      );
    } catch (e) {
      print("vbtcCompileData error");
      print(e);
      return null;
    }
  }

  Future<String?> vbtcDefaultImageData() async {
    try {
      final result = await getJson('/btc/vbtc-image-data/');
      return result['data'];
    } catch (e) {
      print("vbtcDefaultImageData error");

      print(e);
      return null;
    }
  }

  Future<bool?> verifyNftOwnership(String signature) async {
    try {
      final result = await postJson("/nft/verify-ownership/",
          params: {'signature': signature});

      final Map<String, dynamic> data = result['data'];

      if (data.containsKey("verified")) {
        return data['verified'] == true;
      }
      Toast.error();
      return null;
    } catch (e) {
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  /// Sets the explorer's asset URLs for [scId]. Spyglass accepts the first
  /// set on its own but only replaces URLs it already holds when the request
  /// carries a token signed by the NFT owner (`POST /api/auth/sign-token/`),
  /// so the owner's [authToken] is always sent.
  Future<bool> associateMedia(
    String scId,
    Map<String, String> mediaMap, {
    required String authToken,
  }) async {
    try {
      final result = await postJson(
        "/media/associate-media/$scId/",
        params: {'media_map': mediaMap},
        headers: {'Authorization': 'basic $authToken'},
      );

      print(result);

      return true;
    } catch (e) {
      print(e);
      return false;
    }
  }

  // ─── vBTC V2 ────────────────────────────────────────────────────────────────

  Future<List<BtcWebVbtcToken>> getWebVbtcV2Tokens(String address) async {
    try {
      final response = await getJson('/btc/vbtc-v2/$address/');

      final results = response['results'];
      final List<BtcWebVbtcToken> tokens = [];
      for (final result in results) {
        result['address'] = address;
        result['version'] = 2;
        tokens.add(BtcWebVbtcToken.fromJson(result));
      }

      return tokens;
    } catch (e) {
      print(e);
      return [];
    }
  }

  Future<BtcWebVbtcToken> getWebVbtcV2TokenDetail(String scIdentifier) async {
    try {
      final response = await getJson('/btc/vbtc-v2/detail/$scIdentifier/');
      response['version'] = 2;
      // The V2 detail endpoint returns addresses map with balances,
      // but no single 'address' field — set a placeholder for the model
      if (!response.containsKey('address')) {
        response['address'] = response['owner_address'] ?? '';
      }
      return BtcWebVbtcToken.fromJson(response);
    } catch (e) {
      print(e);
      throw "Error getting V2 token details";
    }
  }

  // --- V2 Ownership Transfer ---

  Future<dynamic> getVbtcOwnershipTransferData({
    required String scIdentifier,
    required String toAddress,
    required String locator,
  }) async {
    try {
      final response = await getJson(
        '/btc/vbtc-v2/ownership-transfer/$scIdentifier/$toAddress/$locator/',
      );
      return response;
    } catch (e) {
      print(e);
      throw "Error getting ownership transfer data";
    }
  }

  // --- V2 Ceremony (MPC) ---

  Future<Map<String, dynamic>> prepareV2Ceremony(String ownerAddress) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/ceremony/prepare/',
        params: {'owner_address': ownerAddress},
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error preparing V2 ceremony";
    }
  }

  Future<Map<String, dynamic>> executeV2Ceremony({
    required String ceremonyId,
    required String sessionId,
    required String ownerAddress,
    required String startSignature,
    required int startTimestamp,
    required String shareDistributionSignature,
    required int shareDistributionTimestamp,
    List<Map<String, dynamic>>? sessions,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/ceremony/execute/',
        params: {
          'ceremony_id': ceremonyId,
          'session_id': sessionId,
          'owner_address': ownerAddress,
          'start_signature': startSignature,
          'start_timestamp': startTimestamp,
          'share_distribution_signature': shareDistributionSignature,
          'share_distribution_timestamp': shareDistributionTimestamp,
          // Every text of every prepared session, signed: Spyglass passes these to the node in place of the four above.
          if (sessions != null) 'sessions': sessions,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error executing V2 ceremony";
    }
  }

  Future<Map<String, dynamic>> getV2CeremonyStatus(String ceremonyId) async {
    try {
      final response = await getJson('/btc/vbtc-v2/ceremony/$ceremonyId/');
      return response;
    } catch (e) {
      print(e);
      throw "Error getting V2 ceremony status";
    }
  }

  // --- V2 Contract Creation ---

  Future<Map<String, dynamic>> prepareV2Create({
    required String ownerAddress,
    required String name,
    required String description,
    required String ticker,
    required String ceremonyId,
    required int timestamp,
    required String uniqueId,
    required String ownerSignature,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/create/prepare/',
        params: {
          'owner_address': ownerAddress,
          'name': name,
          'description': description,
          'ticker': ticker,
          'ceremony_id': ceremonyId,
          'timestamp': timestamp,
          'unique_id': uniqueId,
          'owner_signature': ownerSignature,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error preparing V2 contract creation";
    }
  }

  Future<Map<String, dynamic>> sendV2Create({
    required String hash,
    required String signature,
    required String publicKey,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/create/send/',
        params: {
          'hash': hash,
          'signature': signature,
          'public_key': publicKey,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error sending V2 contract creation";
    }
  }

  // --- V2 Transfer ---

  Future<Map<String, dynamic>> prepareV2Transfer({
    required String scIdentifier,
    required String fromAddress,
    required String toAddress,
    required double amount,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/transfer/prepare/',
        params: {
          'sc_identifier': scIdentifier,
          'from_address': fromAddress,
          'to_address': toAddress,
          'amount': amount,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason (e.g. "A withdrawal is already in progress
      // ...") for userErrorMessage instead of a fixed English string.
      rethrow;
    }
  }

  Future<Map<String, dynamic>> sendV2Transfer({
    required String hash,
    required String signature,
    required String publicKey,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/transfer/send/',
        params: {
          'hash': hash,
          'signature': signature,
          'public_key': publicKey,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason (e.g. "A withdrawal is already in progress
      // ...") for userErrorMessage instead of a fixed English string.
      rethrow;
    }
  }

  // --- V2 Withdrawal Request ---

  Future<Map<String, dynamic>> prepareV2WithdrawalRequest({
    required String scIdentifier,
    required String requestorAddress,
    required String btcAddress,
    required double amount,
    required int feeRate,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/request/prepare/',
        params: {
          'sc_identifier': scIdentifier,
          'requestor_address': requestorAddress,
          'btc_address': btcAddress,
          'amount': amount,
          'fee_rate': feeRate,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason (e.g. "A withdrawal is already in progress
      // ...") for userErrorMessage instead of a fixed English string.
      rethrow;
    }
  }

  /// One withdrawal request drawn from several vaults (Core's
  /// `GetRawRequestWithdrawalMultiTxData`). [inputs] are the wallet's shares
  /// (`sc_identifier`, `amount`); Core checks each against chain state before
  /// handing out the hash, which goes through [sendV2WithdrawalRequest].
  Future<Map<String, dynamic>> prepareV2WithdrawalRequestMulti({
    required String requestorAddress,
    required String btcAddress,
    required double totalAmount,
    required int feeRate,
    required List<Map<String, dynamic>> inputs,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/multi/prepare/',
        params: {
          'requestor_address': requestorAddress,
          'btc_address': btcAddress,
          'total_amount': totalAmount,
          'fee_rate': feeRate,
          'inputs': inputs,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason for userErrorMessage instead of a fixed
      // English string.
      rethrow;
    }
  }

  Future<Map<String, dynamic>> sendV2WithdrawalRequest({
    required String hash,
    required String signature,
    required String publicKey,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/request/send/',
        params: {
          'hash': hash,
          'signature': signature,
          'public_key': publicKey,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason (e.g. "A withdrawal is already in progress
      // ...") for userErrorMessage instead of a fixed English string.
      rethrow;
    }
  }

  // --- V2 Withdrawal Complete (FROST) ---

  Future<Map<String, dynamic>> prepareV2WithdrawalComplete({
    required String scIdentifier,
    required String withdrawalRequestHash,
    required String ownerAddress,
  }) async {
    try {
      // A refusal, or a watched vault's answer for a closed withdrawal, comes
      // back as HTTP 500 with a body the caller reads.
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/complete/prepare/',
        params: {
          'sc_identifier': scIdentifier,
          'withdrawal_request_hash': withdrawalRequestHash,
          'owner_address': ownerAddress,
        },
        validateStatus: (status) => status != null && status < 600,
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error preparing V2 withdrawal completion";
    }
  }

  /// Where a withdrawal stands if its vault is one the chain watches, or null
  /// when it is not (or the explorer gave no usable answer).
  ///
  /// Asks the same route as [prepareV2WithdrawalComplete]: for a watched vault
  /// the node signs and records nothing there and answers with the
  /// withdrawal's state instead; for any other vault the answer is a FROST
  /// preparation with no side effects, which this ignores. A watched answer
  /// for a closed withdrawal comes back as HTTP 500, so statuses below 600 are
  /// read as data. A vault found not to be watched is remembered for the
  /// session, so later resumes skip the full preparation.
  Future<WatchedWithdrawal?> getV2WatchedWithdrawal({
    required String scIdentifier,
    required String withdrawalRequestHash,
    required String ownerAddress,
  }) async {
    if (_vaultsNotWatched.contains(scIdentifier)) return null;
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/complete/prepare/',
        params: {
          'sc_identifier': scIdentifier,
          'withdrawal_request_hash': withdrawalRequestHash,
          'owner_address': ownerAddress,
        },
        validateStatus: (status) => status != null && status < 600,
      );
      final data = response['data'] is Map ? Map<String, dynamic>.from(response['data']) : null;
      if (WatchedWithdrawal.isFrostPreparation(data)) {
        _vaultsNotWatched.add(scIdentifier);
        return null;
      }
      return WatchedWithdrawal.fromCompletionAnswer(data);
    } catch (e) {
      print(e);
      return null;
    }
  }

  /// Kicks off FROST signing asynchronously. Returns a job_id to poll.
  ///
  /// [startSignatures] carries one entry per transaction input beyond the
  /// first: `{'input_index': k, 'signature': ...}` for the matching
  /// StartMessages[k] from the prepare response. Input 0's signature always
  /// travels in [startSignature] — the node requires it there and ignores
  /// index-0 entries in the array. Omitted for single-input withdrawals.
  Future<Map<String, dynamic>> executeV2WithdrawalComplete({
    required String scIdentifier,
    required String withdrawalRequestHash,
    required String ownerAddress,
    required String sessionId,
    required String startSignature,
    required int startTimestamp,
    required String shareDistributionSignature,
    required int shareDistributionTimestamp,
    double amount = 0,
    String btcDestination = '',
    int feeRate = 0,
    List<Map<String, dynamic>>? startSignatures,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/complete/execute/',
        params: {
          'sc_identifier': scIdentifier,
          'withdrawal_request_hash': withdrawalRequestHash,
          'owner_address': ownerAddress,
          'session_id': sessionId,
          'start_signature': startSignature,
          'start_timestamp': startTimestamp,
          'share_distribution_signature': shareDistributionSignature,
          'share_distribution_timestamp': shareDistributionTimestamp,
          'amount': amount,
          'btc_destination': btcDestination,
          'fee_rate': feeRate,
          if (startSignatures != null && startSignatures.isNotEmpty)
            'start_signatures': startSignatures,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error executing V2 withdrawal completion";
    }
  }

  /// Polls the FROST signing job status. Returns signed BTC tx hex when complete.
  ///
  /// Spyglass reports a failed ceremony as HTTP 500 and an unknown or expired
  /// job as HTTP 404, both with the JSON body the poll loop and the stale-job
  /// probe are written for (`status`, `success`, `message`, `failure_code`,
  /// `retryable`). Those statuses must come back as data: thrown, they are
  /// indistinguishable from a transient network error, so a failed ceremony
  /// polls for the full budget and the stored job is resumed forever. Only a
  /// genuinely unparseable response (proxy error page, timeout) still throws.
  Future<Map<String, dynamic>> getV2WithdrawalCompleteStatus(String jobId) async {
    try {
      final response = await getJson(
        '/btc/vbtc-v2/withdraw/complete/status/$jobId/',
        validateStatus: (status) => status != null && status < 600,
      );
      return response;
    } catch (e) {
      print(e);
      throw "Error checking withdrawal completion status";
    }
  }

  /// Broadcast a signed Bitcoin transaction hex to the network via Spyglass.
  Future<Map<String, dynamic>> broadcastBtcTransaction(String rawTxHex) async {
    try {
      final response = await postJson(
        '/btc/broadcast/',
        params: {'raw_tx_hex': rawTxHex},
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error broadcasting BTC transaction";
    }
  }

  // --- V2 Withdrawal Complete TX (Step 4 — record on VFX chain) ---

  Future<Map<String, dynamic>> prepareV2WithdrawalCompleteTx({
    required String scIdentifier,
    required String fromAddress,
    required String withdrawalRequestHash,
    required String btcTransactionHash,
    required double amount,
    required String btcDestination,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/complete/tx/prepare/',
        params: {
          'sc_identifier': scIdentifier,
          'from_address': fromAddress,
          'withdrawal_request_hash': withdrawalRequestHash,
          'btc_transaction_hash': btcTransactionHash,
          'amount': amount,
          'btc_destination': btcDestination,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error preparing withdrawal completion TX";
    }
  }

  Future<Map<String, dynamic>> sendV2WithdrawalCompleteTx({
    required String hash,
    required String signature,
    required String publicKey,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/complete/tx/send/',
        params: {
          'hash': hash,
          'signature': signature,
          'public_key': publicKey,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      throw "Error sending withdrawal completion TX";
    }
  }

  // --- V2 Withdrawal Cancel ---

  Future<Map<String, dynamic>> prepareV2WithdrawalCancel({
    required String scIdentifier,
    required String ownerAddress,
    required String withdrawalRequestHash,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/cancel/prepare/',
        params: {
          'sc_identifier': scIdentifier,
          'owner_address': ownerAddress,
          'withdrawal_request_hash': withdrawalRequestHash,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason (e.g. "A withdrawal is already in progress
      // ...") for userErrorMessage instead of a fixed English string.
      rethrow;
    }
  }

  Future<Map<String, dynamic>> sendV2WithdrawalCancel({
    required String hash,
    required String signature,
    required String publicKey,
  }) async {
    try {
      final response = await postJson(
        '/btc/vbtc-v2/withdraw/cancel/send/',
        params: {
          'hash': hash,
          'signature': signature,
          'public_key': publicKey,
        },
      );
      return response['data'];
    } catch (e) {
      print(e);
      // Keep Spyglass's reason (e.g. "A withdrawal is already in progress
      // ...") for userErrorMessage instead of a fixed English string.
      rethrow;
    }
  }
}

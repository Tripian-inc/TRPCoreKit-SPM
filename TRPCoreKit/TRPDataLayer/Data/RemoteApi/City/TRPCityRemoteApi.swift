//
//  TRPCityRemoteApi.swift
//  TRPDataLayer
//
//  Created by Evren Yaşar on 29.07.2020.
//  Copyright © 2020 Tripian Inc. All rights reserved.
//

import Foundation
import TRPRestKit
import TRPFoundationKit

/// Sehir bilgilenirini API den getiri.
final public class TRPCityRemoteApi: CityRemoteApi {
    
    public init() {}
    
    
    /// Tüm sehirleri getirir.
    ///  AutoPagination true dur. Pagination tamamlandığında sonuc dondururlur
    /// - Parameter completion: Pagination iceride kontrol edilir.
    public func fetchCities(completion: @escaping (CityResultsValue) -> Void) {
        var cities = [TRPCity]()
        
        TRPRestKit().cities(limit: 1000, isAutoPagination: true) { (result, error, pagination) in
            
            if let error = error {
                completion(.failure(error))
                return
            }
            
            if let resultCities = result as? [TRPCityInfoModel] {
                cities.append(contentsOf: CityMapper().map(resultCities))
            }

            guard let pagination = pagination else {
                completion(.success(cities))
                return
            }

            if pagination == Pagination.completed {
                completion(.success(cities))
            }
        }
    }
    
    
    /// Tüm shorex sehirleri getirir.
    ///  AutoPagination true dur. Pagination tamamlandığında sonuc dondururlur
    /// - Parameter completion: Pagination iceride kontrol edilir.
    public func fetchShorexCities(completion: @escaping (CityResultsValue) -> Void) {
        var cities = [TRPCity]()
        
        TRPRestKit().shorexCities() { (result, error, pagination) in
            
            if let error = error {
                completion(.failure(error))
                return
            }
            
            if let resultCities = result as? [TRPCityInfoModel] {
                
                let convertedModels = CityMapper().map(resultCities)
                cities.append(contentsOf: convertedModels)
                completion(.success(cities))
            }
        }
    }
    
    
    /// Fetches a single city. A response that is not a city fails with `TRPErrors.emptyDataOrParserError`.
    /// Completes once per TRPRestKit callback: offline with a cached response, TRPRestKit can call back
    /// twice (success, then failure), so callers must keep only the first result.
    /// - Parameters:
    ///   - cityId: CityId
    public func fetchCity(cityId: Int, completion: @escaping (CityResultValue) -> Void) {

        TRPRestKit().city(with: cityId) { (result, error) in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let city = result as? TRPCityInfoModel else {
                completion(.failure(TRPErrors.emptyDataOrParserError))
                return
            }
            completion(.success(CityMapper().map(city)))
        }

    }
    
    public func fetchCityInformation(cityId: Int, completion: @escaping (CityInformationResultValue) -> Void) {

        TRPRestKit().cityInformation(with: cityId) { (result, error) in
            if let error = error {
                completion(.failure(error))
                return
            }

            if let cityInformation = result as? TRPCityInformationDataJsonModel {
                let convertedModel = CityInformationMapper().map(cityInformation)
                completion(.success(convertedModel))
            }
        }

    }

    /// Fetches a city by name using search parameter
    /// - Parameters:
    ///   - name: City name to search for
    ///   - completion: Completion handler with TRPCity result
    public func fetchCityByName(_ name: String, completion: @escaping (CityResultValue) -> Void) {

        TRPRestKit().cities(search: name, limit: 1) { (result, error, _) in

            if let error = error {
                completion(.failure(error))
                return
            }

            if let resultCities = result as? [TRPCityInfoModel], let firstCity = resultCities.first {
                let convertedModel = CityMapper().map(firstCity)
                completion(.success(convertedModel))
            } else {
                completion(.failure(GeneralError.customMessage("City not found: \(name)")))
            }
        }
    }

    /// Resolves city IDs for given coordinates using the resolveCities API
    /// - Parameters:
    ///   - coordinates: Array of TRPLocation coordinates to resolve
    ///   - completion: Completion handler with array of city IDs (in same order as coordinates)
    public func resolveCities(coordinates: [TRPLocation], completion: @escaping (Result<[Int], Error>) -> Void) {

        TRPRestKit().resolveCities(coordinates: coordinates) { (result, error) in

            if let error = error {
                completion(.failure(error))
                return
            }

            // Unwrap the optional first
            guard let unwrappedResult = result else {
                completion(.failure(GeneralError.customMessage("Cities resolve API returned nil")))
                return
            }

            // Parse as array of TRPCityResolveInfoModel (TRPRestKit model)
            if let models = unwrappedResult as? [TRPCityResolveInfoModel] {
                let cityIds = models.map { $0.cityId }
                completion(.success(cityIds))
                return
            }

            // Backward compatibility: Try parsing as array of integers
            if let cityIds = unwrappedResult as? [Int] {
                completion(.success(cityIds))
                return
            }

            completion(.failure(GeneralError.customMessage("Unexpected response format for cities/resolve API")))
        }
    }

}

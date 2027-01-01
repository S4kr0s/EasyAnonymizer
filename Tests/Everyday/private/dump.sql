-- MySQL dump, host: db-prod-2.nordlys.internal
CREATE TABLE `customers` (`id` int NOT NULL, `first_name` varchar(40), `last_name` varchar(40), `mail` varchar(80), `city` varchar(40), `created` datetime, `status` varchar(10), `note` text);
INSERT INTO `customers` VALUES (1,'Anneke','Lund','anneke.lund@nordlys.test','Bergen','2024-03-01 10:00:00','active','Calls often, knows Torvald from sales'),(2,'Tendai','Moyo','tmoyo@example.net','Harare','2024-03-02 11:00:00','blocked',NULL);
